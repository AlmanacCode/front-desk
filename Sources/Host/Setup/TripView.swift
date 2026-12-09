// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import SwiftUI
import Wire

/// The trip, as setup's window shows it: the switch's mark, what macOS will show next, and the one
/// thing to do. While the user is in System Settings the guide card speaks for it.
struct TripView: View {
    let setup: Setup

    /// Each switch and whether it is on, for the guide card's status pills.
    static func switches(stamps: Set<Permission>) -> [StatusPill.Item] {
        [
            StatusPill.Item(id: "apps", label: "Apps", done: stamps.contains(.accessibility)),
            StatusPill.Item(id: "screen", label: "Screen", done: stamps.contains(.screenRecording)),
        ]
    }

    private var screenConsent: Bool { setup.current == .screenRecording && setup.canTryScreen }

    private var symbol: String { setup.current == .accessibility ? "hand.raised.fill" : "macwindow" }

    var body: some View {
        StepPage(step: .permissions) {
            VStack(spacing: 0) {
                if screenConsent { Spacer(minLength: 0) }
                IconBadge(symbol: symbol, tint: Ink.accent, done: setup.stamps.contains(setup.current))
                    .padding(.top, screenConsent ? 0 : 18)
                VStack(spacing: 6) {
                    Text(TripWords.title(setup.current))
                        .font(Ink.display(22))
                        .tracking(-0.4)
                        .foregroundStyle(Ink.ink)
                    Text(TripWords.line(setup))
                        .font(Ink.body)
                        .foregroundStyle(Ink.muted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 480)
                        .fixedSize(horizontal: false, vertical: true)
                        .id(TripWords.line(setup))
                        .transition(.opacity)
                }
                .padding(.top, 14)
                if !screenConsent && (setup.stuck || !setup.copies.isEmpty) {
                    help.padding(.top, 14)
                } else if !screenConsent {
                    Storyboard(permission: setup.current, appName: setup.appName, now: storyboardStep)
                        .padding(.top, 22)
                }
                action.padding(.top, 22)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 32)
        }
        .animation(.easeOut(duration: 0.18), value: TripWords.line(setup))
    }

    /// What to do when the switch won't take, and where every copy of the app is.
    private var help: some View {
        ScrollView {
            VStack(spacing: 5) {
                if setup.stuck {
                    Text(
                        "Select the old \(setup.appName) row and click −. Click +, choose the app below, and turn it on. Ask an administrator if the switch is locked."
                    )
                }
                Text(setup.appPath).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
                if !setup.copies.isEmpty {
                    Text("Other copies found. If one is running, quit it and open this copy in Finder.")
                    ForEach(setup.copies, id: \.path) { Text($0.label).textSelection(.enabled) }
                }
            }
            .font(Ink.small)
            .foregroundStyle(Ink.muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(12)
        }
        .frame(maxWidth: 500, maxHeight: 110)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Ink.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Ink.line))
    }

    private var storyboardStep: Int? {
        switch setup.phase {
        case .announce, .stamped: nil
        case .asking, .prompt, .promptGone: 0
        case .settings, .away: 1
        }
    }

    private var announcing: Bool {
        if case .announce = setup.phase { return true }
        return false
    }

    /// Help for when the switch doesn't take: only once the user has been to System Settings, or
    /// macOS needs a reopen.
    private var troubleshooting: Bool { !announcing || setup.needsReopen || setup.stuck }

    /// One button and one way out. The first press asks macOS, whose own prompt adds the app's row
    /// and opens the pane; after that the button opens the pane directly.
    private var action: some View {
        VStack(spacing: 12) {
            if screenConsent {
                Button(setup.captureFailed ? "Try screen access again" : "Try screen access") {
                    Task { await setup.tryScreenAccess() }
                }
                .disabled(setup.checkingScreen)
                .buttonStyle(InkButtonStyle())
                .keyboardShortcut(.defaultAction)
            } else {
                Button("Open System Settings") {
                    if announcing && !setup.needsReopen { setup.turnOn() } else { setup.openPane() }
                }
                .buttonStyle(InkButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
            HStack(spacing: 18) {
                if !screenConsent && troubleshooting {
                    Button("I’ve turned it on") { setup.confirmedGrant() }.buttonStyle(QuietButtonStyle())
                }
                if setup.needsReopen || (setup.current == .accessibility && setup.stuck) {
                    Button("Reopen \(setup.appName)") { setup.manualReopen() }.buttonStyle(QuietButtonStyle())
                }
                if setup.current == .screenRecording {
                    Button("Continue without screen access") { setup.continueWithoutScreen() }
                        .buttonStyle(QuietButtonStyle())
                } else {
                    Button("Not now") { setup.notNow() }.buttonStyle(QuietButtonStyle())
                }
            }
        }
    }
}

/// The trip's words, shared by setup's window and the guide card so they never disagree.
@MainActor
enum TripWords {
    static func title(_ permission: Permission) -> String {
        switch permission {
        case .accessibility: "Allow app control"
        case .screenRecording: "Allow screen access"
        }
    }

    /// What macOS will say, in one honest line, before it says it.
    static func macOSWords(_ permission: Permission) -> String {
        switch permission {
        case .accessibility: "macOS will say “control this computer”. That’s how it names this switch."
        case .screenRecording:
            "macOS will say “record this computer’s screen and audio”. Agents only see the apps they use, and never hear audio."
        }
    }

    static func benefit(_ permission: Permission) -> String {
        switch permission {
        case .accessibility: "This lets agents click and type for you."
        case .screenRecording: "This lets agents see the apps they work in."
        }
    }

    /// The line under the title in setup's window: one short sentence.
    static func line(_ setup: Setup) -> String {
        if setup.needsReopen { return "Reopen \(setup.appName) so macOS can apply the switch." }
        if setup.current == .screenRecording && setup.canTryScreen {
            if setup.captureFailed { return "Screen access didn’t work. Try again, or continue without it." }
            return "If macOS asks, choose Allow so agents can take screenshots."
        }
        return "Turn on \(setup.appName) in Privacy & Security → \(SystemSettings.paneName(setup.current))."
    }

    /// The line for the switch just turned on; the next switch speaks for itself once its own title
    /// shows.
    static func stampedLine(_ setup: Setup) -> String {
        switch setup.current {
        case .accessibility:
            return "That’s on. Agents can click and type for you now."
        case .screenRecording:
            return "Screen Recording is on."
        }
    }
}

/// The card under System Settings: the app's icon, one line, and a pill for each switch.
struct GuideCardView: View {
    let setup: Setup
    @State private var help = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            AppIcon(size: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(headline)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Ink.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Ink.muted)
                    .lineSpacing(1)
                    .fixedSize(horizontal: false, vertical: true)
                if case .settings = setup.phase {
                    HStack(spacing: 10) {
                        if help {
                            Text("Privacy & Security › \(SystemSettings.paneName(setup.current))")
                                .font(.system(size: 12))
                                .foregroundStyle(Ink.muted)
                        }
                        Button(help ? "Take me there" : "Can’t find it?") {
                            if help { setup.openPane() } else { help = true }
                        }
                        .buttonStyle(QuietButtonStyle())
                    }
                    .padding(.top, 4)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 6) {
                ForEach(TripView.switches(stamps: setup.stamps)) { StatusPill(item: $0) }
            }
        }
        .padding(16)
        .frame(width: GuideCard.size.width, height: GuideCard.size.height - 12, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Ink.card)
                .shadow(color: .black.opacity(0.14), radius: 12, y: 5)
        )
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Ink.line))
        .frame(width: GuideCard.size.width, height: GuideCard.size.height, alignment: .bottom)
        .animation(.easeOut(duration: 0.18), value: headline)
    }

    private var headline: String {
        switch setup.phase {
        case .announce: "One more, so agents can see the apps they work in."
        case .asking, .prompt, .promptGone: "Click “Open System Settings”."
        case .settings, .away:
            if case .addButton = setup.target {
                "Click +, then choose \(setup.appName)."
            } else {
                "Turn on \(setup.appName)."
            }
        case .stamped: setup.stamps.count < Permission.allCases.count ? "That’s one." : "That’s both. Heading back."
        }
    }

    private var detail: String {
        switch setup.phase {
        case .announce: TripWords.macOSWords(setup.current)
        case .asking, .prompt, .promptGone: "macOS takes you to the right page."
        case .settings, .away:
            if case .addButton = setup.target {
                "It isn’t in the list yet. \(TripWords.benefit(setup.current))"
            } else if case .row = setup.target {
                "It’s circled. \(TripWords.benefit(setup.current)) macOS may ask for Touch ID or your password."
            } else if setup.stuck {
                "Look for the row with this icon. Other apps’ switches don’t count."
            } else {
                "\(TripWords.benefit(setup.current)) macOS may ask for Touch ID or your password."
            }
        case .stamped: TripWords.stampedLine(setup)
        }
    }
}

/// One switch's status on the guide card: a green check once it is on, an empty ring until then.
struct StatusPill: View {
    struct Item: Identifiable, Equatable {
        let id: String
        let label: String
        let done: Bool
    }

    let item: Item

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(item.done ? Ink.success : Ink.muted.opacity(0.6))
            Text(item.label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(item.done ? Ink.ink : Ink.muted)
        }
        .padding(.horizontal, 8)
        .frame(width: 78, height: 22, alignment: .leading)
        .background {
            // Circular, not continuous: a continuous curve on a full capsule leaves the fill's
            // corners flatter than the border's.
            let shape = Capsule(style: .circular)
            shape.fill(Ink.paper).overlay(shape.strokeBorder(Ink.line))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.label)
        .accessibilityValue(item.done ? "On" : "Off")
    }
}
