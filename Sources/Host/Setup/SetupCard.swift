// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import Observation
import SwiftUI
import Wire

/// The cards under the menu bar item: one at a time, never a macOS notification. Each is a
/// non-activating panel, so whatever the user is typing into keeps the keyboard, and each stays
/// until the user acts on it or what it is about is over.
@MainActor
@Observable
final class SetupCard {
    enum Form: Equatable {
        /// An agent asked before setup was done: "Claude Code wants to use Notes."
        case contact(agent: String, app: String?)
        /// Setup is done and that agent is at work; Stop stays here for its first run.
        case carryingOn(agent: String, app: String?, session: SessionKey)
        /// A switch was turned off after setup.
        case fix(Permission)
        case resume
    }

    struct Actions {
        var letsGo: @MainActor () -> Void = {}
        var notNow: @MainActor () -> Void = {}
        var stop: @MainActor (SessionKey) -> Void = { _ in }
        var fix: @MainActor () -> Void = {}
        var resume: @MainActor () -> Void = {}
    }

    private(set) var form: Form?
    @ObservationIgnored var actions = Actions()
    /// Where the menu bar item is, so the card hangs under it.
    @ObservationIgnored var anchor: @MainActor () -> NSRect? = { nil }
    /// Called when a card that needs the user comes or goes, for the menu bar glyph.
    @ObservationIgnored var changed: @MainActor () -> Void = {}
    @ObservationIgnored private var panel: NSPanel?
    /// The carrying-on card folds away once its agent was seen working and then stopped.
    @ObservationIgnored private var seenWorking = false

    static let width: CGFloat = 400
    /// False in tests: the card keeps its form without putting a panel on the screen.
    private let onScreen: Bool

    init(onScreen: Bool = true) {
        self.onScreen = onScreen
    }

    /// Whether the card asks something of the user: the menu bar glyph shows its dot meanwhile.
    var needsYou: Bool {
        switch form {
        case .contact, .fix, .resume: true
        case .carryingOn, nil: false
        }
    }

    func show(_ form: Form) {
        let arriving = self.form == nil
        self.form = form
        seenWorking = false
        present(arriving: arriving)
        changed()
    }

    func hide() {
        guard form != nil else { return }
        form = nil
        changed()
        guard let panel else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.15 : 0.18
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                if self.form == nil { panel.orderOut(nil) }
            }
        }
    }

    /// The agents working now; the carrying-on card folds away when its agent's first run ends.
    func working(_ sessions: [WorkingSession]) {
        guard case .carryingOn(_, _, let session) = form else { return }
        if sessions.contains(where: { $0.session == session }) {
            seenWorking = true
        } else if seenWorking {
            hide()
        }
    }

    private func present(arriving: Bool) {
        guard onScreen else { return }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        // Measured on a view of its own: the panel's view leaves sizing to the panel.
        let size = NSSize(
            width: Self.width, height: NSHostingView(rootView: SetupCardView(card: self)).fittingSize.height)
        let item = anchor()
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        let visibleAnchor = item.flatMap { frame in screen?.frame.intersects(frame) == true ? frame : nil }
        let frame = Self.frame(size: size, under: visibleAnchor, on: screen)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if arriving {
            // Slides down from the menu bar item, fading in.
            panel.setFrame(reduceMotion ? frame : frame.offsetBy(dx: 0, dy: 14), display: false)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.15 : 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
            panel.animator().alphaValue = 1
        }
    }

    /// Under the menu bar item, its right edge lined up with the item's, kept on the display.
    static func frame(size: NSSize, under item: NSRect?, on screen: NSScreen?) -> NSRect {
        let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1_280, height: 800)
        let right = min((item?.maxX ?? area.maxX - 12) + 12, area.maxX - 8)
        let top = (item?.minY ?? area.maxY) - 6
        return NSRect(
            x: max(area.minX + 8, right - size.width), y: top - size.height, width: size.width, height: size.height)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 160),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        let hosting = NSHostingView(rootView: SetupCardView(card: self))
        hosting.sizingOptions = []
        panel.contentView = hosting
        return panel
    }
}

/// What a card says, by form. Written from 03's copy deck.
struct SetupCardView: View {
    let card: SetupCard

    var body: some View {
        Group {
            switch card.form {
            case .contact(let agent, let app): contact(agent, app)
            case .carryingOn(let agent, let app, let session): carryingOn(agent, app, session)
            case .fix(let permission): fix(permission)
            case .resume:
                VStack(alignment: .leading, spacing: 14) {
                    title("\(Product.name) reopened")
                    HStack(spacing: 16) {
                        Spacer()
                        Button("Not now") { card.hide() }.buttonStyle(QuietButtonStyle())
                        Button("Resume Setup") { card.actions.resume() }.buttonStyle(InkButtonStyle())
                    }
                }
            case nil: Color.clear.frame(height: 1)
            }
        }
        .padding(16)
        .frame(width: SetupCard.width - 24, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Ink.card)
                .shadow(color: .black.opacity(0.14), radius: 14, y: 6)
        )
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Ink.line))
        .padding(12)
        .animation(.easeOut(duration: 0.18), value: card.form)
    }

    private func contact(_ agent: String, _ app: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            AgentPill(name: agent, size: 11)
            title(app.map { "\(agent) wants to use \($0)" } ?? "\(agent) wants to use your apps")
                .padding(.top, 12)
            Text("Finish setup before \(agent) tries again.")
                .font(Ink.small)
                .foregroundStyle(Ink.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            HStack(spacing: 16) {
                Spacer()
                Button("Not now") { card.actions.notNow() }.buttonStyle(QuietButtonStyle())
                Button("Let’s go") { card.actions.letsGo() }.buttonStyle(InkButtonStyle())
            }
            .padding(.top, 14)
        }
    }

    private func carryingOn(_ agent: String, _ app: String?, _ session: SessionKey) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            AgentPill(name: agent, size: 11)
            title(app.map { "\(agent) is back at work in \($0)" } ?? "\(agent) is back at work")
                .padding(.top, 12)
            HStack(spacing: 8) {
                Text("Stop it anytime:").font(Ink.small).foregroundStyle(Ink.muted)
                HStack(spacing: 4) { ForEach(["⌃", "⌘", "esc"], id: \.self) { MiniKeycap(symbol: $0) } }
                Spacer()
                Button("Stop") { card.actions.stop(session) }.buttonStyle(InkButtonStyle())
            }
            .padding(.top, 12)
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold))
            .tracking(-0.2)
            .foregroundStyle(Ink.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func fix(_ permission: Permission) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                IconBadge(symbol: "exclamationmark.triangle.fill", tint: Ink.accent, size: 30)
                title(
                    permission == .accessibility
                        ? "Agents can’t use your apps anymore"
                        : "Agents can’t see the apps they work in anymore"
                )
                .padding(.top, 5)
                Spacer(minLength: 0)
                Button {
                    card.hide()
                } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(QuietButtonStyle())
                .accessibilityLabel("Close")
            }
            Text("Open setup to restore access in System Settings.")
                .font(Ink.small)
                .foregroundStyle(Ink.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 42)
            HStack {
                Spacer()
                Button("Fix it") { card.actions.fix() }.buttonStyle(InkButtonStyle())
            }
        }
    }
}

#if DEBUG
    extension SetupCard {
        /// A card held on one form, for drawing it in tests.
        static func preview(_ form: Form) -> SetupCard {
            let card = SetupCard(onScreen: false)
            card.form = form
            return card
        }
    }
#endif
