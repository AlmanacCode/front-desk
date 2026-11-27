// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import ApplicationServices
import Core

/// Finds this app's row in the System Settings list that is open, through System Settings'
/// accessibility tree, so setup can ring it. Needs the first switch: before it is on, macOS lets
/// setup see nothing inside System Settings, and the guide card speaks alone.
@MainActor
final class SettingsRowFinder {
    enum Target: Equatable {
        /// Our row, its name and its switch, in AppKit screen coordinates.
        case row(NSRect)
        /// No row for us in the list yet: the + button that adds one.
        case addButton(NSRect)

        var frame: NSRect {
            switch self {
            case .row(let frame), .addButton(let frame): frame
            }
        }
    }

    /// The row found last time: re-reading its frame is cheap; searching the tree is not.
    private var row: AXUIElement?
    private var lastSearch: ContinuousClock.Instant?

    /// The target to ring now, or nil when System Settings is not open or cannot be read.
    func find(appName: String, at now: ContinuousClock.Instant) -> Target? {
        guard AXIsProcessTrusted(),
            let settings = NSRunningApplication.runningApplications(withBundleIdentifier: SystemSettings.bundleID)
                .first
        else { return nil }
        if let row, let frame = visibleFrame(of: row) { return .row(frame) }
        // 1 s between searches: a search walks a few hundred elements of another app.
        if let lastSearch, now - lastSearch < Timing.setupFacts { return nil }
        lastSearch = now
        let application = AXUIElementCreateApplication(settings.processIdentifier)
        // 0.25 s per call: a System Settings that hangs must not stall setup's window.
        AXUIElementSetMessagingTimeout(application, 0.25)
        guard let window = Self.element(application, kAXFocusedWindowAttribute) else { return nil }
        var found: AXUIElement?
        var add: AXUIElement?
        Self.walk(window) { element, role in
            if role == kAXStaticTextRole, Self.string(element, kAXValueAttribute) == appName {
                found = Self.rowContaining(element)
            } else if role == kAXButtonRole, add == nil, Self.isAddButton(element) {
                add = element
            }
            return found == nil
        }
        if let found {
            row = found
            AXUIElementPerformAction(found, "AXScrollToVisible" as CFString)
            return visibleFrame(of: found).map(Target.row)
        }
        return add.flatMap { Self.frame($0) }.map(Target.addButton)
    }

    /// Forgets the row, for the next switch or the next visit.
    func reset() {
        row = nil
        lastSearch = nil
    }

    /// The row's frame, or nil when it is gone or scrolled out of its list.
    private func visibleFrame(of element: AXUIElement) -> NSRect? {
        guard let frame = Self.frame(element) else {
            row = nil
            return nil
        }
        var parent = Self.element(element, kAXParentAttribute)
        while let current = parent {
            if Self.string(current, kAXRoleAttribute) == kAXScrollAreaRole {
                guard let visible = Self.frame(current), visible.intersects(frame) else { return nil }
                return frame.intersection(visible)
            }
            parent = Self.element(current, kAXParentAttribute)
        }
        return frame
    }

    /// The + under a privacy list: titled "+", or described as "Add".
    private static func isAddButton(_ button: AXUIElement) -> Bool {
        if string(button, kAXTitleAttribute) == "+" { return true }
        return string(button, kAXDescriptionAttribute)?.localizedCaseInsensitiveCompare("add") == .orderedSame
    }

    /// The row holding the name: the nearest parent wide enough to also hold the switch.
    private static func rowContaining(_ text: AXUIElement) -> AXUIElement {
        var current = text
        for _ in 0..<4 {
            guard let parent = element(current, kAXParentAttribute), let frame = frame(parent) else { break }
            current = parent
            if frame.width > 300 { break }
        }
        return current
    }

    /// Visits the tree breadth first until `visit` returns false, at most 4,000 elements.
    private static func walk(_ root: AXUIElement, _ visit: (AXUIElement, String) -> Bool) {
        var queue = [root]
        var index = 0
        while index < queue.count, index < 4_000 {
            let element = queue[index]
            index += 1
            guard visit(element, string(element, kAXRoleAttribute) ?? kAXUnknownRole) else { return }
            var children: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
                let list = children as? [AXUIElement]
            {
                queue.append(contentsOf: list)
            }
        }
    }

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success, let value,
            CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    /// The element's frame in AppKit screen coordinates.
    private static func frame(_ element: AXUIElement) -> NSRect? {
        var position: CFTypeRef?
        var size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
            AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
            let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var point = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &point),
            AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &extent), extent.width > 0
        else { return nil }
        return SystemSettings.appKitFrame(CGRect(origin: point, size: extent))
    }
}
