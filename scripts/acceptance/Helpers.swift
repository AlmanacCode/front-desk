// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors
//
// Stand-ins for the acceptance runs in a separate macOS account. Built by keyboard-stays-yours and
// pointer-and-keys-stay-yours, copied to main.swift and compiled with InputEcho.swift; never run in
// anyone's own session. One binary, chosen by bundle id or first argument (InputEcho.swift lists
// its own):
//
//   Typing Target.app   the person's app: in front, logs every key it receives to $LOG/target.log
//                       ("key ..."), and every event, text change and drop (InputEcho's lines)
//   Save Pad.app        sandboxed (id local.acceptance.savepad.<run>), window behind, a Save
//                       sheet open (drawn by another process);
//                       being sandboxed it cannot write a log: read it with `savename`
//   Note Pad.app        an ordinary text view in a window behind
//   helpers hid-type TEXT     types TEXT as hardware-level key events (the "person"), only while one
//                             of the stand-ins is in front; exit 3 when another app is
//   helpers hid-chord         presses ⌃⌘⎋ (Stop) the same way
//   helpers press-when-front BUNDLE-ID KEY SECONDS
//                             waits until that app is in front, then presses KEY at once (the person
//                             acting during a moment in front); exit 3 if it never came forward
//   helpers savename PID      prints the Save sheet's name field, read through Accessibility
//   helpers text PID          prints the text of the app's first text view, the same way
//   helpers watch-front FILE  until killed, appends to FILE every app activation (NSWorkspace) and
//                             every change of the owner of the topmost window on screen (window
//                             server order, Front Desk's cursor overlay left out):
//                             "<ms since 1970> activate|top <pid> <bundle id>"
//   helpers press PID TITLE   presses the Save sheet's button with that title through Accessibility
//   helpers where             prints "front=<pid> holder=<pid> ax=<pid>": the app in front, the window
//                             server's key focus and Accessibility's focused element ("unknown" if unread)
//   helpers clip              prints the pasteboard's change count and text

import AppKit
import Carbon

let log = ProcessInfo.processInfo.environment["FD_ACCEPTANCE_LOG"] ?? NSTemporaryDirectory()

func append(_ file: String, _ line: String) {
    let url = URL(filePath: log).appending(path: file)
    let data = Data((line + "\n").utf8)
    if let handle = try? FileHandle(forWritingTo: url) {
        handle.seekToEndOfFile()
        handle.write(data)
        try? handle.close()
    } else {
        try? data.write(to: url)
    }
}

final class TypingTarget: NSObject, NSApplicationDelegate {
    var window: NSWindow?
    let log = EchoLog(file: "target.log")
    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(
            contentRect: NSRect(x: 200, y: 200, width: 500, height: 300), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.title = "Typing Target"
        let field = EchoText(frame: window.contentView!.bounds.insetBy(dx: 0, dy: 30).offsetBy(dx: 0, dy: 30))
        field.file = "target.log"
        field.name = "person"
        window.contentView?.addSubview(field)
        addPersonExtras(to: window, text: field)
        // With Stage Manager on, the person's app comes forward on a display of its own: Stage
        // Manager keeps one stage per display, so the Save pad stays on stage on the first one.
        let screens = NSScreen.screens
        if stageManager, screens.count > 1 {
            let area = screens[1].visibleFrame
            window.setFrameOrigin(NSPoint(x: area.minX + 200, y: area.minY + 200))
        }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(field)
        self.window = window
        log.start()
        NSApp.activate()
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            append("target.log", "key \(event.charactersIgnoringModifiers ?? "") \(Int(Date().timeIntervalSince1970 * 1_000))")
            return event
        }
    }
}

final class SavePad: NSObject, NSApplicationDelegate {
    var window: NSWindow?
    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(
            contentRect: NSRect(x: 260, y: 260, width: 520, height: 360), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.title = "Save Pad"
        // Behind everything, as an app the person isn't using. With Stage Manager on, the suite
        // opens the Save pad in front once instead, so its window is on stage on its display.
        if stageManager {
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderBack(nil)
        }
        self.window = window
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "untitled"
        panel.beginSheetModal(for: window) { _ in }
    }
}

/// Stage Manager draws a window an app shows while it is behind in its strip, where only element
/// actions reach it. The suite passes the setting in: the sandboxed Save pad can't read it.
let stageManager = ProcessInfo.processInfo.environment["FD_ACCEPTANCE_STAGE_MANAGER"] == "1"

/// The stand-ins' bundle ids: the person's keys go only to them, never to a real app.
/// Stand-in bundle ids start with this; the sandboxed one carries the run's own suffix (see
/// `savepad_id` in keyboard-stays-yours).
let standInPrefix = "local.acceptance."
/// The person's own app: the only one their keys and clicks go to.
let personStandIn = "local.acceptance.typingtarget"

func frontBundle() -> String? { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }

/// Keys come from the HID system's own event source, as a keyboard's do: they move the window
/// server's "last key" counters and reach every session tap like real typing. Only the posting
/// process id differs from hardware (macOS stamps it), and Front Desk counts any process that is
/// not itself or another agent as the person.
let hid = CGEventSource(stateID: .hidSystemState)

/// Exits with 3 (a gap in the test, not a result) when an app other than the person's stand-in is in
/// front: the key would land in someone's real app, or in an app the agent is using.
func requireStandInInFront() {
    guard let front = frontBundle(), front == personStandIn else {
        FileHandle.standardError.write(Data("not typing: \(frontBundle() ?? "nothing") is in front\n".utf8))
        exit(3)
    }
}

final class NotePad: NSObject, NSApplicationDelegate {
    var window: NSWindow?
    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(
            contentRect: NSRect(x: 320, y: 320, width: 480, height: 300), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.title = "Note Pad"
        let text = NSTextView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(text)
        window.makeFirstResponder(text)
        window.orderBack(nil)
        self.window = window
    }
}

func post(_ code: CGKeyCode, flags: CGEventFlags = []) {
    requireStandInInFront()
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: hid, virtualKey: code, keyDown: down)
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
        usleep(30_000)
    }
}

func type(_ text: String) {
    for character in text.utf16 {
        requireStandInInFront()
        requireNoModifierHeld()
        let down = CGEvent(keyboardEventSource: hid, virtualKey: 0, keyDown: true)
        var unit = character
        down?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unit)
        down?.post(tap: .cghidEventTap)
        let up = CGEvent(keyboardEventSource: hid, virtualKey: 0, keyDown: false)
        up?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unit)
        up?.post(tap: .cghidEventTap)
        usleep(60_000)
    }
}

/// Polls every 5 ms until `bundle` is in front, then types `key` at once.
func pressWhenFront(_ bundle: String, _ key: String, within seconds: Double) {
    let deadline = Date().addingTimeInterval(seconds)
    while frontBundle() != bundle {
        guard Date() < deadline else {
            FileHandle.standardError.write(Data("\(bundle) never came to the front\n".utf8))
            exit(3)
        }
        usleep(5_000)
    }
    type(key)
}

func value<T>(_ element: AXUIElement, _ name: String) -> T? {
    var out: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success else { return nil }
    return out as? T
}

/// The value of the first element with `role` under `element`, depth first.
func firstValue(_ element: AXUIElement, role: String, depth: Int = 0) -> String? {
    if value(element, kAXRoleAttribute) as String? == role { return value(element, kAXValueAttribute) }
    guard depth < 6 else { return nil }
    for child in value(element, kAXChildrenAttribute) as [AXUIElement]? ?? [] {
        if let found = firstValue(child, role: role, depth: depth + 1) { return found }
    }
    return nil
}

/// The Save sheet's name field. It is drawn by another process, so it names no AXWindow; it is the
/// sheet's first text field.
func saveName(_ pid: pid_t) -> String? {
    let windows: [AXUIElement] = value(AXUIElementCreateApplication(pid), kAXWindowsAttribute) ?? []
    for window in windows {
        for sheet in (value(window, kAXChildrenAttribute) as [AXUIElement]? ?? [])
        where value(sheet, kAXRoleAttribute) as String? == kAXSheetRole {
            for field in (value(sheet, kAXChildrenAttribute) as [AXUIElement]? ?? [])
            where value(field, kAXRoleAttribute) as String? == kAXTextFieldRole {
                return value(field, kAXValueAttribute)
            }
        }
    }
    return nil
}

/// The window server's key-focus process, or nil when it cannot be read. `SLPSGetKeyFocusProcess`
/// answers only a process that has a window-server connection (without one it fails with 1003), so
/// the connection is opened first. Unreadable is reported as unknown, never as a pid.
func keyFocus() -> Int32? {
    typealias Get = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> Int32
    typealias PID = @convention(c) (UnsafeRawPointer, UnsafeMutablePointer<pid_t>) -> Int32
    typealias Connection = @convention(c) () -> UInt32
    guard let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
        let connection = dlsym(sky, "SLSMainConnectionID"), let get = dlsym(sky, "SLPSGetKeyFocusProcess"),
        let pid = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "GetProcessPID")
    else { return nil }
    guard unsafeBitCast(connection, to: Connection.self)() != 0 else { return nil }
    var psn = [UInt32](repeating: 0, count: 2)
    var other = [UInt64](repeating: 0, count: 2)
    let status = psn.withUnsafeMutableBytes { p in
        other.withUnsafeMutableBytes { unsafeBitCast(get, to: Get.self)(p.baseAddress!, $0.baseAddress!) }
    }
    guard status == 0, psn != [0, 0] else { return nil }
    var out: pid_t = 0
    let found = psn.withUnsafeBytes { unsafeBitCast(pid, to: PID.self)($0.baseAddress!, &out) }
    return found == 0 && out > 0 ? out : nil
}

/// The process of Accessibility's system-wide focused element: a second witness of where keys go.
func focusedElementProcess() -> Int32? {
    let systemWide = AXUIElementCreateSystemWide()
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &value) == .success,
        let value, CFGetTypeID(value) == AXUIElementGetTypeID()
    else { return nil }
    var pid: pid_t = 0
    return AXUIElementGetPid(value as! AXUIElement, &pid) == .success && pid > 0 ? pid : nil
}

/// Records every change of the front: what the person sees and where their keys go.
func watchFront(_ path: String) -> Never {
    FileManager.default.createFile(atPath: path, contents: nil)
    guard let file = FileHandle(forWritingAtPath: path) else { exit(73) }
    file.seekToEndOfFile()
    func note(_ kind: String, _ pid: pid_t) {
        let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "-"
        let ms = Int(Date().timeIntervalSince1970 * 1_000)
        file.write(Data("\(ms) \(kind) \(pid) \(bundle)\n".utf8))
    }
    NSWorkspace.shared.notificationCenter.addObserver(
        forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { notification in
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        note("activate", app?.processIdentifier ?? -1)
    }
    var top: pid_t = -1
    Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        // The topmost ordinary window: layer 0, not a sliver, and not Front Desk's own. The engine
        // draws the agent cursor in transparent screen-sized layer-0 windows pinned above the
        // target; they never take key or activation, and would hide the window the person sees.
        let owner = windows.first { window in
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                ((window[kCGWindowBounds as String] as? [String: Double])?["Height"] ?? 0) > 40,
                let pid = window[kCGWindowOwnerPID as String] as? pid_t
            else { return false }
            // The engine has no bundle id of its own; its executable sits inside Front Desk's bundle.
            let app = NSRunningApplication(processIdentifier: pid)
            let ours = (app?.bundleIdentifier ?? "").hasPrefix("com.usealmanac.computeruse")
                || (window[kCGWindowOwnerName as String] as? String) == "computer-use-engine"
            return !ours
        }?[kCGWindowOwnerPID as String] as? pid_t ?? -1
        if owner != top {
            top = owner
            note("top", owner)
        }
    }
    RunLoop.main.run()
    exit(0)
}

/// Presses a button of the app's Save sheet by title: the sheet's own buttons are drawn by another
/// process, so they are found under the sheet, not the window.
func pressSheetButton(_ pid: pid_t, _ title: String) -> Bool {
    func find(_ element: AXUIElement, _ depth: Int) -> AXUIElement? {
        if value(element, kAXRoleAttribute) as String? == kAXButtonRole, value(element, kAXTitleAttribute) as String? == title {
            return element
        }
        guard depth < 8 else { return nil }
        for child in value(element, kAXChildrenAttribute) as [AXUIElement]? ?? [] {
            if let found = find(child, depth + 1) { return found }
        }
        return nil
    }
    let windows: [AXUIElement] = value(AXUIElementCreateApplication(pid), kAXWindowsAttribute) ?? []
    guard let button = windows.lazy.compactMap({ find($0, 0) }).first else { return false }
    return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
}

let arguments = CommandLine.arguments.dropFirst()
switch Bundle.main.bundleIdentifier.map({ $0.split(separator: ".").prefix(3).joined(separator: ".") }) {
case "local.acceptance.typingtarget":
    let delegate = TypingTarget()
    NSApplication.shared.delegate = delegate
    NSApplication.shared.run()
case "local.acceptance.notepad":
    let delegate = NotePad()
    NSApplication.shared.delegate = delegate
    NSApplication.shared.run()
case "local.acceptance.savepad":
    let delegate = SavePad()
    NSApplication.shared.delegate = delegate
    NSApplication.shared.run()
case "local.acceptance.echopad":
    let delegate = EchoPad()
    NSApplication.shared.delegate = delegate
    NSApplication.shared.run()
default:
    if echoCommand(Array(arguments)) { exit(0) }
    switch arguments.first {
    case "hid-type": type(arguments.dropFirst().joined(separator: " "))
    case "press-when-front":
        let rest = Array(arguments.dropFirst())
        guard rest.count == 3, let seconds = Double(rest[2]) else { exit(64) }
        pressWhenFront(rest[0], rest[1], within: seconds)
    case "savename":
        guard let pid = arguments.dropFirst().first.flatMap({ pid_t($0) }) else { exit(64) }
        print(saveName(pid) ?? "unknown")
    case "watch-front":
        guard let path = arguments.dropFirst().first else { exit(64) }
        watchFront(path)
    case "press":
        let rest = Array(arguments.dropFirst())
        guard rest.count == 2, let pid = pid_t(rest[0]) else { exit(64) }
        exit(pressSheetButton(pid, rest[1]) ? 0 : 1)
    case "text":
        guard let pid = arguments.dropFirst().first.flatMap({ pid_t($0) }) else { exit(64) }
        print(firstValue(AXUIElementCreateApplication(pid), role: kAXTextAreaRole) ?? "unknown")
    case "hid-chord":
        // Only the Stop chord is needed: ⌃⌘⎋.
        post(CGKeyCode(kVK_Escape), flags: [.maskControl, .maskCommand])
    case "where":
        // "unknown" is a measurement gap, never a pid: the script tells it apart from a failure.
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let holder = keyFocus()
        print(
            "front=\(front.map(String.init) ?? "unknown") holder=\(holder.map(String.init) ?? "unknown") ax=\(focusedElementProcess().map(String.init) ?? "unknown")")
    case "clip":
        print("count=\(NSPasteboard.general.changeCount) text=\(NSPasteboard.general.string(forType: .string) ?? "")")
    default:
        FileHandle.standardError.write(
            Data("helpers: hid-type TEXT | hid-chord | press-when-front ID KEY SECONDS | savename PID | text PID | watch-front FILE | press PID TITLE | where | clip\n".utf8))
        exit(64)
    }
}
