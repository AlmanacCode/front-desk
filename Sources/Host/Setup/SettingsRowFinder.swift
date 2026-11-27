// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import ApplicationServices
import Core
import Wire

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

    private var lastSearch: ContinuousClock.Instant?
    private var cached: Target?

    /// A ring is an aid for a unique visible match in the expected pane. The instructions work
    /// without the tree, and nothing here scrolls or changes another app's UI.
    func find(appName: String, permission: Permission, at now: ContinuousClock.Instant) -> Target? {
        guard AXIsProcessTrusted(),
            let settings = NSRunningApplication.runningApplications(withBundleIdentifier: SystemSettings.bundleID).first
        else {
            reset()
            return nil
        }
        let application = AXUIElementCreateApplication(settings.processIdentifier)
        AXUIElementSetMessagingTimeout(application, Timing.settingsAXTimeout)
        guard let window = Self.element(application, kAXFocusedWindowAttribute),
            Self.isExpectedPane(Self.string(window, kAXTitleAttribute), permission: permission)
        else {
            reset()
            return nil
        }
        if let lastSearch, now - lastSearch < Timing.setupFacts { return cached }
        lastSearch = now
        var rows: [NSRect] = []
        var matches = 0
        Self.walk(window) { element, role in
            if role == kAXStaticTextRole, Self.string(element, kAXValueAttribute) == appName {
                matches += 1
                if let row = Self.rowContaining(element), let frame = Self.visibleFrame(of: row) {
                    rows.append(frame)
                }
            }
            return matches < 2
        }
        cached = Self.unambiguousRow(matches: matches, visible: rows)
        return cached
    }

    static func isExpectedPane(_ title: String?, permission: Permission) -> Bool {
        switch permission {
        case .accessibility: title == "Accessibility"
        case .screenRecording: title == "Screen Recording" || title == "Screen & System Audio Recording"
        }
    }

    static func unambiguousRow(matches: Int, visible: [NSRect]) -> Target? {
        matches == 1 && visible.count == 1 ? visible.first.map(Target.row) : nil
    }

    func reset() {
        cached = nil
        lastSearch = nil
    }

    /// The row's frame, or nil when it is gone or scrolled out of its list.
    private static func visibleFrame(of element: AXUIElement) -> NSRect? {
        guard let frame = Self.frame(element) else { return nil }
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

    /// Match a row containing a switch. Changed Settings layouts use the manual path.
    private static func rowContaining(_ text: AXUIElement) -> AXUIElement? {
        var current = text
        for _ in 0..<4 {
            guard let parent = element(current, kAXParentAttribute) else { return nil }
            let role = string(parent, kAXRoleAttribute)
            if role == kAXRowRole { return parent }
            current = parent
        }
        return nil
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
