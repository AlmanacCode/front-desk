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
                VStack(spacing: 18) {
                    AppIcon(size: 64)
                    Text("Move to Applications").font(Ink.display(30)).foregroundStyle(Ink.ink)
                    Text(InstalledApp.moveInstruction)
                        .font(Ink.body).foregroundStyle(Ink.muted)
                    Text(setup.appPath).font(Ink.small).foregroundStyle(Ink.muted).textSelection(.enabled)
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
                .frame(width: 300, height: 300)
                .padding(.leading, 40)
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                title
                    .font(Ink.display(34))
                    .foregroundStyle(Ink.ink)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(bodyText)
                    .font(Ink.body)
                    .foregroundStyle(Ink.muted)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 16)
                Text("One minute, once.")
                    .font(Ink.body.weight(.medium))
                    .foregroundStyle(Ink.ink)
                    .padding(.top, 10)
                Button("Let’s go") { setup.letsGo() }
                    .buttonStyle(InkButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .padding(.top, 28)
                Spacer()
                Text("Nothing about you leaves this Mac.")
                    .font(Ink.small)
                    .foregroundStyle(Ink.muted)
                    .padding(.bottom, 30)
            }
            .padding(.leading, 40)
            .padding(.trailing, 44)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var title: Text { Text.headline("Let your agents ", italic: "use", " your Mac.") }

    private var bodyText: String { "They work in your apps behind your windows. Your pointer stays yours." }
}

/// A switch that was turned off is back on: the stamp lands, and the window closes itself.
struct FixedView: View {
    let setup: Setup

    var body: some View {
        VStack(spacing: 22) {
            NameTag(spots: TripView.spots(stamps: setup.stamps))
            Text.headline("You’re ", italic: "set", ".")
                .font(Ink.display(30))
                .foregroundStyle(Ink.ink)
            Text("Agents can use your apps again.")
                .font(Ink.body)
                .foregroundStyle(Ink.muted)
            Spacer()
        }
        .frame(maxHeight: .infinity, alignment: .top)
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
