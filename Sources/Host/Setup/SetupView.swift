// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import SwiftUI
import Wire

/// The setup window's content: one moment at a time, cross-fading from one to the next.
struct SetupView: View {
    let setup: Setup

    var body: some View {
        ZStack {
            switch setup.screen {
            case .move:
                VStack(spacing: 0) {
                    AppIcon(size: 64)
                    Text("Move to Applications")
                        .font(Ink.display(24)).tracking(-0.4).foregroundStyle(Ink.ink)
                        .padding(.top, 18)
                    Text(InstalledApp.moveInstruction)
                        .font(Ink.body).foregroundStyle(Ink.muted)
                        .multilineTextAlignment(.center)
                        .padding(.top, 8)
                    Text(setup.appPath)
                        .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Ink.muted)
                        .textSelection(.enabled)
                        .padding(.top, 14)
                }
                .padding(32)
            case .hello: HelloView(setup: setup)
            case .trip: TripView(setup: setup)
            case .watch: WatchView(setup: setup)
            case .browser: BrowserSetupView(setup: setup)
            case .ready: ReadyView(setup: setup)
            case .fixed: FixedView(setup: setup)
            }
        }
        .transition(.opacity)
        .animation(.easeOut(duration: 0.2), value: setup.screen)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Ink.paper)
    }
}

/// Hello: what this is, in one line, and one button.
struct HelloView: View {
    let setup: Setup

    var body: some View {
        HStack(spacing: 0) {
            MiniDesk()
                .frame(width: 280, height: 280)
                .padding(.leading, 40)
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                Text("Let your agents use your Mac.")
                    .font(Ink.display(30))
                    .tracking(-0.5)
                    .foregroundStyle(Ink.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Background control for your real Mac apps and logged-in browser tabs.")
                    .font(Ink.body)
                    .foregroundStyle(Ink.muted)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
                Button("Get started") { setup.letsGo() }
                    .buttonStyle(InkButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .padding(.top, 26)
                Spacer()
                Label("100% local. Nothing leaves your Mac.", systemImage: "lock.fill")
                    .labelStyle(QuietLine())
                    .padding(.bottom, 28)
            }
            .padding(.leading, 36)
            .padding(.trailing, 44)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A small muted line with its symbol: Hello's privacy line.
private struct QuietLine: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.system(size: 10, weight: .semibold))
            configuration.title.font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(Ink.muted)
    }
}

/// A switch that was turned off is back on: the check shows, and the window closes itself.
struct FixedView: View {
    let setup: Setup

    var body: some View {
        VStack(spacing: 0) {
            IconBadge(symbol: "checkmark", done: true, size: 52)
            Text("You’re all set.")
                .font(Ink.display(24))
                .tracking(-0.4)
                .foregroundStyle(Ink.ink)
                .padding(.top, 20)
            Text("Agents can use your apps again.")
                .font(Ink.body)
                .foregroundStyle(Ink.muted)
                .padding(.top, 6)
        }
        .frame(maxHeight: .infinity)
        .task {
            do {
                try await Task.sleep(for: Timing.practiceStoppedHold + Timing.setupStampHold)
            } catch {
                return
            }
            setup.fixedShown()
        }
    }
}
