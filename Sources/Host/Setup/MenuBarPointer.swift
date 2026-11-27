// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import SwiftUI

/// Shows where Front Desk lives: a small tag with the app's icon flies from setup's window up to
/// the menu bar item, then the dotted ring (the one setup draws in System Settings) circles the
/// item for a few seconds. Click-through and non-activating throughout; once per showing.
@MainActor
final class MenuBarPointer {
    private let ring = RingOverlay(level: .popUpMenu)
    private var panel: NSPanel?
    private var fading: Task<Void, Never>?
    private static let size = NSSize(width: 44, height: 44)

    func point(from start: NSPoint, to item: NSRect) {
        fading?.cancel()
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard !reduceMotion else { return ringItem(item) }
        let panel = self.panel ?? Self.makePanel()
        self.panel = panel
        let from = NSRect(
            x: start.x - Self.size.width / 2, y: start.y - Self.size.height / 2, width: Self.size.width,
            height: Self.size.height)
        let to = NSRect(
            x: item.midX - Self.size.width / 4, y: item.midY - Self.size.height / 4, width: Self.size.width / 2,
            height: Self.size.height / 2)
        panel.setFrame(from, display: false)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.9
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
            panel.animator().setFrame(to, display: true)
        } completionHandler: {
            MainActor.assumeIsolated {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.2
                    panel.animator().alphaValue = 0
                } completionHandler: {
                    MainActor.assumeIsolated { panel.orderOut(nil) }
                }
                self.ringItem(item)
            }
        }
    }

    private func ringItem(_ item: NSRect) {
        ring.show(around: item)
        fading = Task { [weak self] in
            do {
                try await Task.sleep(for: Timing.menuBarRing)
            } catch {
                return
            }
            self?.ring.hide()
        }
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let content = NSHostingView(
            rootView: AppIcon(size: size.width)
                .shadow(color: .black.opacity(0.22), radius: 6, y: 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity))
        content.sizingOptions = []
        panel.contentView = content
        return panel
    }
}
