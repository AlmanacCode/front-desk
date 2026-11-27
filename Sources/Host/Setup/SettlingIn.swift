// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import SwiftUI

/// The one line the user sees while the app moves itself into Applications and reopens: a small
/// paper card in the middle of the screen. It never takes the keyboard; the copy that reopens is
/// the one that greets the user.
@MainActor
final class SettlingIn {
    static let size = NSSize(width: 260, height: 92)
    private var panel: NSPanel?

    func show() {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.contentView = NSHostingView(rootView: SettlingInView())
        if let area = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.midX - Self.size.width / 2, y: area.midY - Self.size.height / 2))
        }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            panel.animator().alphaValue = 1
        }
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

struct SettlingInView: View {
    var body: some View {
        HStack(spacing: 12) {
            AppIcon(size: 30)
            Text("Settling in…").font(Ink.display(20)).foregroundStyle(Ink.ink)
        }
        .frame(width: SettlingIn.size.width - 24, height: SettlingIn.size.height - 24)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Ink.paper)
                .shadow(color: .black.opacity(0.14), radius: 12, y: 6)
        )
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Ink.line))
        .frame(width: SettlingIn.size.width, height: SettlingIn.size.height)
    }
}
