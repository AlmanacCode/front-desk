// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import SwiftUI

/// The small card that travels with the user into System Settings: the app's icon, the name tag
/// with its stamps, and one line about what to do on the page above it. It floats under the
/// System Settings window, follows it, and never takes focus.
@MainActor
final class GuideCard {
    static let size = NSSize(width: 470, height: 150)
    /// The gap between System Settings' bottom edge and the card.
    private static let gap: CGFloat = 14

    private var panel: NSPanel?
    private var content: (() -> AnyView)?

    /// Set once by setup: what the card shows.
    func attach(_ view: @escaping () -> some View) {
        content = { AnyView(view()) }
    }

    /// Places the card by `settings` (System Settings' window) and near `target` (the ringed row),
    /// or hides it.
    func follow(_ settings: NSRect?, visible: Bool, near target: NSRect?) {
        guard visible, let settings else {
            panel?.orderOut(nil)
            return
        }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let screen =
            NSScreen.screens.max {
                func overlap(_ screen: NSScreen) -> CGFloat {
                    let area = screen.frame.intersection(settings)
                    return area.width * area.height
                }
                return overlap($0) < overlap($1)
            } ?? NSScreen.main
        let area = screen?.visibleFrame ?? settings
        let origin = Self.place(beside: settings, near: target, within: area)
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// Width of System Settings' sidebar; the card lines up with the list to its right.
    private static let sidebar: CGFloat = 215

    /// Just under the window, lined up with the list (or the ringed row), when there is room;
    /// otherwise beside the window, level with the row. It never covers System Settings.
    static func place(beside settings: NSRect, near target: NSRect?, within area: NSRect) -> NSPoint {
        let column = target?.midX ?? (settings.minX + sidebar + (settings.width - sidebar) / 2)
        let below = NSPoint(x: column - size.width / 2, y: settings.minY - gap - size.height)
        if below.y >= area.minY + 8 {
            return NSPoint(x: min(max(below.x, area.minX + 8), area.maxX - size.width - 8), y: below.y)
        }
        let level = target.map { $0.midY - size.height / 2 } ?? settings.minY + 24
        let y = min(max(level, area.minY + 8), area.maxY - size.height - 8)
        if settings.maxX + gap + size.width <= area.maxX - 8 { return NSPoint(x: settings.maxX + gap, y: y) }
        if settings.minX - gap - size.width >= area.minX + 8 {
            return NSPoint(x: settings.minX - gap - size.width, y: y)
        }
        // A window as wide as the screen: over its sidebar's foot, away from the list.
        return NSPoint(x: settings.minX + 8, y: max(settings.minY + 8, area.minY + 8))
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let view = NSHostingView(rootView: content?() ?? AnyView(EmptyView()))
        view.frame = NSRect(origin: .zero, size: Self.size)
        panel.contentView = view
        return panel
    }
}
