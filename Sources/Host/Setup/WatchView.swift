// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import SwiftUI

/// Watch it work: a practice agent writes a postcard, keeps going behind this window, and the user
/// stops it with ⌃⌘⎋.
struct WatchView: View {
    let setup: Setup

    var body: some View {
        if let run = setup.practice {
            WatchStage(run: run, skip: { setup.skipPractice() })
        } else {
            VStack(spacing: 20) {
                Text.headline("Watch it ", italic: "work", ".").font(Ink.display(34)).foregroundStyle(Ink.ink)
                Text("Try a short practice with a postcard.").font(Ink.body).foregroundStyle(Ink.muted)
                Button("Start practice") { setup.startPractice() }.buttonStyle(InkButtonStyle())
                Button("Skip practice") { setup.skipPractice() }.buttonStyle(QuietButtonStyle())
            }
        }
    }
}

private struct WatchStage: View {
    let run: PracticeRun
    let skip: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text.headline("Watch it ", italic: "work", ".")
                .font(Ink.display(34))
                .foregroundStyle(Ink.ink)
            HStack(spacing: 8) {
                AgentPill(name: "Practice", size: 12)
                Text(lead).font(Ink.body).foregroundStyle(Ink.muted)
            }
            .padding(.top, 14)
            .animation(.easeOut(duration: 0.18), value: lead)
            notes
                .padding(.top, 22)
            Spacer(minLength: 0)
            Button("Skip practice", action: skip).buttonStyle(QuietButtonStyle())
        }
        .padding(.horizontal, 44)
        .padding(.top, 50)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var lead: String {
        switch run.stage {
        case .starting: "A practice agent is about to write you a postcard."
        case .writing: "It’s writing on the postcard beside this window."
        case .covered, .stopPrompt: "The postcard slipped behind this window. Still going ↘"
        case .stopped: "Stopped."
        case .failed: "That didn’t work."
        }
    }

    @ViewBuilder private var notes: some View {
        switch run.stage {
        case .starting, .writing:
            Note(text: "Your pointer stayed put.")
                .opacity(run.stage == .writing ? 1 : 0)
        case .covered:
            VStack(alignment: .leading, spacing: 10) {
                if run.asksScreenQuestion {
                    Note(
                        text:
                            "macOS asks one last time, in dramatic words. Click Allow. Agents only see the apps they use, and never hear audio."
                    )
                }
                Note(text: "When agents look, macOS shows a screen icon in the menu bar. That’s them.")
            }
            .frame(maxWidth: 400, alignment: .leading)
        case .stopPrompt:
            stopPrompt
        case .stopped:
            Stamp(text: "Stopped", tilt: -6, size: 20)
                .transition(.stampLanding)
                .padding(.top, 8)
                .padding(.leading, 6)
        case .failed(let failure, _):
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Note(text: failure.what)
                    Text(failure.retry)
                        .font(Ink.small)
                        .foregroundStyle(Ink.muted)
                        .padding(.leading, 12)
                }
                .frame(maxWidth: 420, alignment: .leading)
                HStack(spacing: 16) {
                    Button("Try again") { run.retry() }.buttonStyle(InkButtonStyle())
                }
            }
        }
    }

    private var stopPrompt: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Now stop it:")
                .font(Ink.display(22))
                .foregroundStyle(Ink.ink)
            HStack(spacing: 10) {
                Keycap(symbol: "⌃", name: "control", lit: run.held.control)
                Keycap(symbol: "⌘", name: "command", lit: run.held.command)
                Keycap(symbol: "⎋", name: "esc", lit: run.held.escape)
            }
            Text(coachLine)
                .font(Ink.small)
                .foregroundStyle(run.escapeAlone || run.coach ? Ink.ink : Ink.muted)
                .fixedSize(horizontal: false, vertical: true)
                .animation(.easeOut(duration: 0.18), value: coachLine)
            HStack(spacing: 10) {
                Text("or").font(Ink.small).foregroundStyle(Ink.muted)
                Button("Stop") { run.stop() }.buttonStyle(InkButtonStyle())
            }
        }
    }

    private var coachLine: String {
        if run.escapeAlone { return "Almost. Add ⌃ Control and ⌘ Command." }
        if run.coach { return "Hold ⌃ Control and ⌘ Command, then tap ⎋ Escape." }
        return "The same keys stop any agent, from any app."
    }
}

/// One short line with a wine rule beside it.
private struct Note: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1).fill(Ink.accent).frame(width: 2)
            Text(text).font(Ink.body).foregroundStyle(Ink.ink).fixedSize(horizontal: false, vertical: true)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
