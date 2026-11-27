// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import ApplicationServices
import Core
import Darwin

/// Reads where the person's key presses go. Read-only: nothing here moves focus.
///
/// Three witnesses, because the front app alone can be wrong. The window server's key-focus
/// process (`SLPSGetKeyFocusProcess`, looked up at runtime; missing
/// symbols leave it nil) is where key presses actually go. Accessibility's system-wide focused
/// element names the text-input client through public API. The front app and its focused window
/// say where the keyboard belongs.
enum KeyboardReading {
    private typealias ProcessOf = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> Int32
    private typealias FrontProcess = @convention(c) (UnsafeMutableRawPointer) -> Int32
    private typealias PIDOf = @convention(c) (UnsafeRawPointer, UnsafeMutablePointer<pid_t>) -> Int32

    private typealias Connection = @convention(c) () -> UInt32

    private struct Calls: Sendable {
        let keyFocus: ProcessOf
        let front: FrontProcess
        let pid: PIDOf
    }

    private static let calls: Calls? = {
        guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
            let keyFocus = dlsym(skyLight, "SLPSGetKeyFocusProcess"),
            let front = dlsym(skyLight, "_SLPSGetFrontProcess"),
            let pid = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "GetProcessPID"),
            let connection = dlsym(skyLight, "SLSMainConnectionID")
        else { return nil }
        // `SLPSGetKeyFocusProcess` answers only a process connected to the window server; without
        // a connection it fails (1003) and the holder would read as unknown. The host is an app and
        // is connected already; this makes the reading independent of that.
        guard unsafeBitCast(connection, to: Connection.self)() != 0 else { return nil }
        return Calls(
            keyFocus: unsafeBitCast(keyFocus, to: ProcessOf.self), front: unsafeBitCast(front, to: FrontProcess.self),
            pid: unsafeBitCast(pid, to: PIDOf.self))
    }()

    /// Whether the window server's key-focus holder can be read on this macOS. Without it only
    /// Accessibility and the front app witness, which miss a hidden panel that took the keyboard.
    static var readsKeyFocus: Bool { calls != nil }

    /// Where the keyboard is now. Blocks for at most `Timing.keyboardRead` per Accessibility
    /// read; call it off the main thread.
    static func now() -> KeyboardFocus {
        let front = frontProcess() ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
        var focus = KeyboardFocus(
            front: front, holder: keyFocusProcess(), focusedElement: focusedElementProcess(),
            window: front.flatMap(focusedWindow))
        focus.ownerApp = focus.owner.flatMap(ProcessAncestry.responsibleProcess).flatMap {
            $0 == focus.owner ? nil : $0
        }
        return focus
    }

    private static func keyFocusProcess() -> Int32? {
        guard let calls else { return nil }
        var psn = [UInt32](repeating: 0, count: 2)
        // Room for the second out-parameter, a connection id.
        var connection = [UInt64](repeating: 0, count: 2)
        let status = psn.withUnsafeMutableBytes { psnBytes in
            connection.withUnsafeMutableBytes { connectionBytes -> Int32 in
                guard let psn = psnBytes.baseAddress, let connection = connectionBytes.baseAddress else { return -1 }
                return calls.keyFocus(psn, connection)
            }
        }
        guard status == 0, psn != [0, 0] else { return nil }
        return pid(of: psn)
    }

    private static func frontProcess() -> Int32? {
        guard let calls else { return nil }
        var psn = [UInt32](repeating: 0, count: 2)
        let status = psn.withUnsafeMutableBytes { bytes in bytes.baseAddress.map(calls.front) ?? -1 }
        guard status == 0, psn != [0, 0] else { return nil }
        return pid(of: psn)
    }

    private static func pid(of psn: [UInt32]) -> Int32? {
        guard let calls else { return nil }
        var pid: pid_t = 0
        let status = psn.withUnsafeBytes { bytes in bytes.baseAddress.map { calls.pid($0, &pid) } ?? -1 }
        return status == 0 && pid > 0 ? pid : nil
    }

    private static func focusedElementProcess() -> Int32? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, Float(Timing.keyboardRead.timeInterval))
        guard let element: AXUIElement = AppReader.attribute(systemWide, kAXFocusedUIElementAttribute) else {
            return nil
        }
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success && pid > 0 ? pid : nil
    }

    private static func focusedWindow(_ pid: Int32) -> Int? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, Float(Timing.keyboardRead.timeInterval))
        guard let window: AXUIElement = AppReader.attribute(app, kAXFocusedWindowAttribute),
            let number = AppReader.windowNumber
        else { return nil }
        var id: CGWindowID = 0
        return number(window, &id) == .success && id != 0 ? Int(id) : nil
    }

    /// Whether keys or text sent to `window` of `pid` would reach a view another process draws:
    /// the app's focused element is one, or the window shows a sheet that hosts one.
    static func reachesRemotePanel(_ pid: Int32, window: Int) -> Bool {
        let app = AppReader.application(pid)
        if let focused: AXUIElement = AppReader.attribute(app, kAXFocusedUIElementAttribute),
            isRemote(focused, of: pid)
        {
            return true
        }
        let windows: [AXUIElement] = AppReader.attribute(app, kAXWindowsAttribute) ?? []
        guard let number = AppReader.windowNumber,
            let target = windows.first(where: { element in
                var id: CGWindowID = 0
                return number(element, &id) == .success && Int(id) == window
            })
        else { return false }
        let children: [AXUIElement] = AppReader.attribute(target, kAXChildrenAttribute) ?? []
        return children.lazy.filter { (AppReader.attribute($0, kAXRoleAttribute) as String?) == kAXSheetRole }
            .contains { sheet in
                let parts: [AXUIElement] = AppReader.attribute(sheet, kAXChildrenAttribute) ?? []
                return parts.prefix(RemotePanel.sheetChildren).contains { isRemote($0, of: pid) }
            }
    }

    private static func isRemote(_ element: AXUIElement, of pid: Int32) -> Bool {
        var owner: pid_t = 0
        let ownerRead = AXUIElementGetPid(element, &owner) == .success && owner > 0
        return RemotePanel.isRemote(
            role: AppReader.attribute(element, kAXRoleAttribute), windowAbsent: absent(element, kAXWindowAttribute),
            topLevelAbsent: absent(element, kAXTopLevelUIElementAttribute), owner: ownerRead ? owner : nil, of: pid)
    }

    /// An attribute the element answers with no value or does not support; a failed read is not
    /// an absence.
    private static func absent(_ element: AXUIElement, _ name: String) -> Bool {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return error == .noValue || error == .attributeUnsupported
    }
}
