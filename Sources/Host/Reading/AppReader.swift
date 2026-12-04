// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import ApplicationServices
import Core
import Darwin
import Dispatch
import Wire

/// What the host reads from an app with its own Accessibility access: the focused element, the
/// user's selection and the focused window. Accessibility calls block until the app answers, so
/// they run on a concurrent queue with a deadline per observation, never on the main thread
/// or the cooperative pool.
enum AppReader {
    static func focus(_ target: Window) async -> FocusReading {
        await onQueue {
            let read = Read()
            let app = application(target.pid)
            guard let focused: AXUIElement = read.attribute(app, kAXFocusedUIElementAttribute),
                let window: AXUIElement = read.attribute(focused, kAXWindowAttribute),
                read.id(window) == target.number
            else { return .none }
            let attributes = read.attributes(
                focused,
                [
                    kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXSelectedTextAttribute,
                    kAXSelectedRowsAttribute,
                ])
            let roleAndFrame = Read.roleAndFrame(attributes)
            let textRoles = ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"]
            let value: String? =
                roleAndFrame.map { textRoles.contains($0.role) } == true
                ? read.attribute(focused, kAXValueAttribute) : nil
            let selectedText: String? = Read.value(kAXSelectedTextAttribute, in: attributes)
            let selected: [AXUIElement] =
                Read.value(kAXSelectedRowsAttribute, in: attributes)
                ?? read.attribute(focused, kAXSelectedChildrenAttribute) ?? []
            return FocusReading(
                focused: roleAndFrame, selectedText: selectedText,
                selected: selected.prefix(Self.selectedLimit).compactMap(read.roleAndFrame), value: value)
        }
    }

    static func focusedWindow(_ pid: Int32) async -> Int? {
        await onQueue {
            let read = Read()
            guard let window: AXUIElement = read.attribute(application(pid), kAXFocusedWindowAttribute)
            else { return nil }
            return read.id(window)
        }
    }

    /// The app's focused window when Accessibility marks it modal. AppKit makes an app-modal
    /// window the app's key window for as long as it runs, so the focused window is the one to ask.
    static func modalWindow(_ pid: Int32) async -> Int? {
        await onQueue {
            let read = Read()
            guard let window: AXUIElement = read.attribute(application(pid), kAXFocusedWindowAttribute),
                (read.attribute(window, kAXModalAttribute) as Bool?) == true
            else { return nil }
            return read.id(window)
        }
    }

    static func isMinimized(_ target: Window) async -> Bool? {
        await onQueue {
            let read = Read()
            guard
                let windows: [AXUIElement] = read.attribute(application(target.pid), kAXWindowsAttribute),
                let window = windows.first(where: { read.id($0) == target.number })
            else { return nil }
            return read.attribute(window, kAXMinimizedAttribute)
        }
    }

    /// The app's windows by window server number, with titles and attached sheet owners.
    static func windows(_ pid: Int32) async -> AccessibilityWindows {
        await onQueue {
            let read = Read()
            guard let windows: [AXUIElement] = read.attribute(application(pid), kAXWindowsAttribute)
            else { return AccessibilityWindows() }
            var found = AccessibilityWindows()
            for window in windows where read.hasTime {
                guard let own = read.id(window) else { continue }
                found.windows.insert(own)
                let attributes = read.attributes(
                    window,
                    [kAXTitleAttribute, kAXChildrenAttribute, kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute])
                if let frame = Read.roleAndFrame(attributes)?.frame { found.frames[own] = frame }
                if let title: String = Read.value(kAXTitleAttribute, in: attributes), !title.isEmpty {
                    found.titles[own] = title
                }
                let children: [AXUIElement] = Read.value(kAXChildrenAttribute, in: attributes) ?? []
                if children.count <= 5 {
                    let axApp = application(pid)
                    AXUIElementSetAttributeValue(axApp, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
                    AXUIElementSetAttributeValue(axApp, "AXManualAccessibility" as CFString, kCFBooleanTrue)
                }
                for child in children where read.hasTime {
                    guard (read.attribute(child, kAXRoleAttribute) as String?) == kAXSheetRole else {
                        continue
                    }
                    if let sheet = read.id(child), sheet != own { found.owners[sheet] = own }
                }
            }
            return found
        }
    }

    /// Enables Chromium/Electron/Aperitif web accessibility attributes on a running process.
    static func enableChromiumAccessibility(_ pid: Int32) async {
        await onQueue {
            let axApp = application(pid)
            AXUIElementSetAttributeValue(axApp, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(axApp, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
    }

    /// Moves and resizes the app's first AX window to the requested global rect.
    static func moveFirstWindow(of pid: Int32, to rect: CGRect) async -> Bool {
        await onQueue {
            let read = Read()
            guard let windows: [AXUIElement] = read.attribute(application(pid), kAXWindowsAttribute),
                let window = windows.first
            else { return false }
            var origin = rect.origin
            var size = rect.size
            guard let posVal = AXValueCreate(.cgPoint, &origin),
                let sizeVal = AXValueCreate(.cgSize, &size)
            else { return false }
            let posErr = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posVal)
            _ = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal)
            return posErr == .success
        }
    }

    /// Counts accessible nodes inside an app's first window up to `limit`, used to confirm that a
    /// Chromium/Electron `AXWebArea` has finished hydrating.
    static func windowNodeCount(of pid: Int32, limit: Int) async -> Int {
        await onQueue {
            let read = Read()
            guard let windows: [AXUIElement] = read.attribute(application(pid), kAXWindowsAttribute),
                let root = windows.first
            else { return 0 }
            var stack: [(AXUIElement, Int)] = [(root, 0)]
            var count = 0
            while let (node, depth) = stack.popLast(), count < limit, read.hasTime {
                count += 1
                if depth >= 16 { continue }
                if let kids: [AXUIElement] = read.attribute(node, kAXChildrenAttribute) {
                    for kid in kids.prefix(limit - count) {
                        stack.append((kid, depth + 1))
                    }
                }
            }
            return count
        }
    }

    typealias WindowNumber = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    static let windowNumber: WindowNumber? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow")
        else { return nil }
        return unsafeBitCast(symbol, to: WindowNumber.self)
    }()

    /// More selected rows than this say only "many": the trailer lists them, and a select-all in a
    /// long list should not fill the output.
    private static let selectedLimit = 20

    private static let queue = DispatchQueue(label: "accessibility reads", attributes: .concurrent)

    static func onQueue<Value: Sendable>(_ body: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: body()) }
        }
    }

    static func application(_ pid: Int32) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, Float(Timing.accessibilityRead.timeInterval))
        return app
    }

    static func attribute<Value>(_ element: AXUIElement, _ name: String) -> Value? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
            return nil
        }
        return value as? Value
    }

    /// AX timeouts attach to a single reference, so apply the remaining budget to each object
    /// before messaging it, including objects returned by prior reads.
    struct Read {
        private let deadline = ContinuousClock.now + Timing.accessibilityRead

        var hasTime: Bool { ContinuousClock.now < deadline }

        func limit(_ element: AXUIElement) -> Bool {
            let remaining = (deadline - ContinuousClock.now).timeInterval
            guard remaining > 0 else { return false }
            AXUIElementSetMessagingTimeout(element, Float(remaining))
            return true
        }

        func attribute<Value>(_ element: AXUIElement, _ name: String) -> Value? {
            guard limit(element) else { return nil }
            return AppReader.attribute(element, name)
        }

        func id(_ element: AXUIElement) -> Int? {
            guard let number = AppReader.windowNumber, limit(element) else { return nil }
            var id: CGWindowID = 0
            return number(element, &id) == .success && id != 0 ? Int(id) : nil
        }

        /// Preserve the AX deadline and fall back when a provider rejects the whole batch.
        func attributes(_ element: AXUIElement, _ names: [String]) -> [String: CFTypeRef] {
            guard limit(element) else { return [:] }
            var reply: CFArray?
            let status = AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &reply)
            if status == .success, let slots = reply as? [CFTypeRef], slots.count == names.count {
                return Dictionary(
                    uniqueKeysWithValues: zip(names, slots).compactMap { name, value in
                        let type = CFGetTypeID(value)
                        if type == CFNullGetTypeID() { return nil }
                        if type == AXValueGetTypeID(),
                            AXValueGetType(unsafeDowncast(value, to: AXValue.self)) == .axError
                        {
                            return nil
                        }
                        return (name, value)
                    })
            }
            return Dictionary(
                uniqueKeysWithValues: names.compactMap { name in
                    (attribute(element, name) as CFTypeRef?).map { (name, $0) }
                })
        }

        static func value<T>(_ name: String, in attributes: [String: CFTypeRef]) -> T? {
            attributes[name] as? T
        }

        func roleAndFrame(_ element: AXUIElement) -> (role: String, frame: Rect)? {
            Self.roleAndFrame(
                attributes(element, [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute]))
        }

        static func roleAndFrame(_ attributes: [String: CFTypeRef]) -> (role: String, frame: Rect)? {
            guard let role: String = value(kAXRoleAttribute, in: attributes),
                let position: AXValue = value(kAXPositionAttribute, in: attributes),
                let size: AXValue = value(kAXSizeAttribute, in: attributes)
            else { return nil }
            var point = CGPoint.zero
            var extent = CGSize.zero
            guard AXValueGetValue(position, .cgPoint, &point), AXValueGetValue(size, .cgSize, &extent)
            else {
                return nil
            }
            return (role, Rect(x: point.x, y: point.y, width: extent.width, height: extent.height))
        }
    }
}
