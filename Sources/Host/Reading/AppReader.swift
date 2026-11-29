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
            let roleAndFrame = read.roleAndFrame(focused)
            let textRoles = ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"]
            let value: String? =
                roleAndFrame.map { textRoles.contains($0.role) } == true
                ? read.attribute(focused, kAXValueAttribute) : nil
            let selectedText: String? = read.attribute(focused, kAXSelectedTextAttribute)
            let selected: [AXUIElement] =
                read.attribute(focused, kAXSelectedRowsAttribute)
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

    /// Chrome's AXWindow may carry AXDocument. On versions that expose the document URL only
    /// on the web area, descend native containers and stop at the page boundary.
    static func browserSurface(_ target: Window) async -> MacAccess.BrowserSurface {
        await onQueue {
            let read = Read()
            guard let windows: [AXUIElement] = read.attribute(application(target.pid), kAXWindowsAttribute),
                let window = windows.first(where: { read.id($0) == target.number })
            else { return .unavailable }
            if let document: String = read.attribute(window, kAXDocumentAttribute), !document.isEmpty {
                return .page(url: document)
            }
            let search = webArea(in: window, read: read)
            guard let page = search.page else { return search.complete ? .native : .unavailable }
            let url: URL? = read.attribute(page, kAXURLAttribute)
            return .page(url: url?.absoluteString)
        }
    }

    private static func webArea(in window: AXUIElement, read: Read) -> (page: AXUIElement?, complete: Bool) {
        var pending = [window]
        var visited = Set<AXUIElement>()
        var complete = true
        var index = 0
        while index < pending.count, read.hasTime {
            let node = pending[index]
            index += 1
            guard visited.insert(node).inserted else { continue }
            let role: String? = read.attribute(node, kAXRoleAttribute)
            if role == "AXWebArea" { return (node, true) }
            if role == nil { complete = false }
            guard read.limit(node) else { return (nil, false) }
            var value: CFTypeRef?
            switch AXUIElementCopyAttributeValue(node, kAXChildrenAttribute as CFString, &value) {
            case .noValue, .attributeUnsupported: continue
            case .success:
                if let children = value as? [AXUIElement] {
                    pending.append(contentsOf: children)
                } else {
                    complete = false
                }
            default: complete = false
            }
        }
        return (nil, complete && index == pending.count)
    }

    /// A printable mnemonic belongs to the open File menu only. Check its exact window, the
    /// live enabled item, and Chrome's focus after the menu search. A cell must never receive it.
    static func fileMenuIsReady(_ target: Window, titles: [String]) async -> Bool {
        await onQueue {
            let read = Read()
            let app = application(target.pid)
            guard let windows: [AXUIElement] = read.attribute(app, kAXWindowsAttribute),
                let window = windows.first(where: { read.id($0) == target.number }),
                let page = webArea(in: window, read: read).page,
                let children: [AXUIElement] = read.attribute(page, kAXChildrenAttribute)
            else { return false }
            var pending = children
            var index = 0
            var menus: [AXUIElement] = []
            while index < pending.count, read.hasTime {
                let child = pending[index]
                index += 1
                let role: String? = read.attribute(child, kAXRoleAttribute)
                if role == kAXMenuRole {
                    menus.append(child)
                } else if [kAXGroupRole, "AXUnknown", "AXScrollArea"].contains(role) {
                    let nested: [AXUIElement] = read.attribute(child, kAXChildrenAttribute) ?? []
                    pending.append(contentsOf: nested)
                }
            }
            let items: [AXUIElement] = menus.first.flatMap { read.attribute($0, kAXChildrenAttribute) } ?? []
            let matches = items.filter {
                (read.attribute($0, kAXTitleAttribute) as String?).map(titles.contains) == true
            }
            let enabled = matches.contains {
                (read.attribute($0, kAXRoleAttribute) as String?) == kAXMenuItemRole
                    && (read.attribute($0, kAXEnabledAttribute) as Bool?) == true
            }
            let focused: AXUIElement? = read.attribute(app, kAXFocusedUIElementAttribute)
            let owner: AXUIElement? = focused.flatMap { read.attribute($0, kAXWindowAttribute) }
            let exact = owner.flatMap(read.id) == target.number
            let role: String? = focused.flatMap { read.attribute($0, kAXRoleAttribute) }
            let bar: AXUIElement? =
                role == kAXMenuBarRole ? focused : focused.flatMap { read.attribute($0, kAXParentAttribute) }
            func isFile(_ item: AXUIElement) -> Bool {
                (read.attribute(item, kAXRoleAttribute) as String?) == kAXMenuItemRole
                    && (read.attribute(item, kAXTitleAttribute) as String?) == "File"
            }
            let direct = focused.map(isFile) == true
            let selected: [AXUIElement] = bar.flatMap { read.attribute($0, kAXSelectedChildrenAttribute) } ?? []
            let active = selected.count == 1 && selected.first.map(isFile) == true
            let isBar = bar.flatMap { read.attribute($0, kAXRoleAttribute) as String? } == kAXMenuBarRole
            return read.hasTime && menus.count == 1 && enabled && exact && isBar
                && (direct || (role == kAXMenuBarRole && active))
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
            guard let windows: [AXUIElement] = read.attribute(application(target.pid), kAXWindowsAttribute),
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
                if let title: String = read.attribute(window, kAXTitleAttribute), !title.isEmpty {
                    found.titles[own] = title
                }
                let children: [AXUIElement] = read.attribute(window, kAXChildrenAttribute) ?? []
                if found.titles[own] == nil, children.count == 1,
                    (read.attribute(window, kAXSubroleAttribute) as String?) == kAXDialogSubrole,
                    isDictationView(children[0], read: read)
                {
                    found.inputOverlays.insert(own)
                    continue
                }
                for child in children where read.hasTime {
                    guard (read.attribute(child, kAXRoleAttribute) as String?) == kAXSheetRole else { continue }
                    if let sheet = read.id(child), sheet != own { found.owners[sheet] = own }
                }
            }
            return found
        }
    }

    /// AppKit exposes the dictation service through a host-owned proxy. The stable button identifier
    /// distinguishes it from ordinary untitled dialogs without matching a localized description.
    private static func isDictationView(_ view: AXUIElement, read: Read) -> Bool {
        guard (read.attribute(view, kAXSubroleAttribute) as String?) == "AXHostingView",
            let buttons: [AXUIElement] = read.attribute(view, kAXChildrenAttribute), buttons.count == 1,
            (read.attribute(buttons[0], kAXRoleAttribute) as String?) == kAXButtonRole
        else { return false }
        return (read.attribute(buttons[0], kAXIdentifierAttribute) as String?) == "siri"
    }

    typealias WindowNumber = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    static let windowNumber: WindowNumber? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else { return nil }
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
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? Value
    }

    /// AX timeouts attach to a single reference, so apply the remaining budget to each object
    /// before messaging it, including objects returned by prior reads.
    struct Read {
        private let deadline: ContinuousClock.Instant

        init(budget: Duration = Timing.accessibilityRead) {
            deadline = .now + budget
        }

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

        func roleAndFrame(_ element: AXUIElement) -> (role: String, frame: Rect)? {
            guard limit(element) else { return nil }
            let attributes = [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute] as CFArray
            var reply: CFArray?
            let status = AXUIElementCopyMultipleAttributeValues(element, attributes, [], &reply)
            if status == .success, let values = reply as? [AnyObject], values.count == 3,
                let role = values[0] as? String, let geometry = Self.geometry(role, values[1], values[2])
            {
                return geometry
            }
            // Providers can reject the batch or omit individual values. Use the remaining budget.
            guard let role: String = attribute(element, kAXRoleAttribute),
                let position: CFTypeRef = attribute(element, kAXPositionAttribute),
                let size: CFTypeRef = attribute(element, kAXSizeAttribute)
            else { return nil }
            return Self.geometry(role, position, size)
        }

        private static func geometry(
            _ role: String, _ position: CFTypeRef, _ size: CFTypeRef
        ) -> (role: String, frame: Rect)? {
            var point = CGPoint.zero
            var extent = CGSize.zero
            guard CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
                AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &point),
                AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &extent)
            else { return nil }
            return (role, Rect(x: point.x, y: point.y, width: extent.width, height: extent.height))
        }
    }
}
