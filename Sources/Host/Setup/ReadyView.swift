// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import SwiftUI

/// The last screen: the agents setup found, each with a printed tag, and the first thing to ask.
struct ReadyView: View {
    let setup: Setup
    @State private var printed: Int
    @State private var stamped: Int
    @State private var copied = false
    @State private var showsChanges = false

    init(setup: Setup) {
        self.setup = setup
        #if DEBUG
            _printed = State(initialValue: setup.tagsPrinted)
            _stamped = State(initialValue: setup.tagsPrinted)
        #else
            _printed = State(initialValue: 0)
            _stamped = State(initialValue: 0)
        #endif
    }

    static let mission = "Open Notes and write me a four-line poem about Thursday."
    static let sentence =
        "To see and operate apps on this Mac, use the `computer` command. Run `computer --help` first."

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !connected.isEmpty {
                // Centred in the window; the cords run up to its top edge.
                tags.frame(maxWidth: .infinity, minHeight: HangingTag.height, alignment: .top)
            }
            Text(headline)
                .font(Ink.display(30))
                .foregroundStyle(Ink.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, connected.isEmpty ? 46 : 18)
            if setup.menuItemSeen != false {
                HStack(spacing: 6) {
                    Text("Its menu, from anywhere:").font(Ink.small).foregroundStyle(Ink.muted)
                    menuKeys
                }
                .padding(.top, 8)
            }
            if connected.isEmpty {
                unknownAgent.padding(.top, 18)
            } else {
                missionCard.padding(.top, 16)
            }
            if setup.limited {
                Text(SetupDecision.limitedMessage).font(Ink.small).foregroundStyle(Ink.muted).padding(.top, 8)
            }
            if !issues.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(issues) { agent in
                            Text("\(agent.name): \(agent.issue ?? "Check the skill files.")").font(Ink.small)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 55)
                Button("Retry") { setup.connectAgents() }.buttonStyle(QuietButtonStyle())
            }
            Spacer(minLength: 8)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    if setup.menuItemSeen == false {
                        hiddenItem
                    } else {
                        if setup.loginEnabled {
                            Text("Open at login: on.").font(Ink.small).foregroundStyle(Ink.muted)
                        } else {
                            HStack {
                                Text(
                                    setup.loginAttempted
                                        ? "macOS did not turn on Open at Login." : "Open at login: off."
                                )
                                .font(Ink.small).foregroundStyle(Ink.muted)
                                Button("Open at login") { setup.openAtLogin() }.buttonStyle(QuietButtonStyle())
                            }
                        }
                    }
                    Button("What setup added") { showsChanges.toggle() }
                        .buttonStyle(QuietButtonStyle())
                        .popover(isPresented: $showsChanges, arrowEdge: .bottom) { changes }
                }
                Spacer()
                Button("Done") { setup.done() }
                    .buttonStyle(InkButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 44)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The window's content runs under its transparent title bar; the tags hang from the very top.
        .ignoresSafeArea(.container, edges: .top)
        .task(id: setup.connections) { await printTags() }
        .task { await lookForMenuItem() }
    }

    private var menuKeys: some View {
        HStack(spacing: 3) { ForEach(["⌃", "⌘", "C"], id: \.self) { MiniKeycap(symbol: $0) } }
    }

    /// A full menu bar hides the item; say so, how to make room, and the way in that needs no icon.
    private var hiddenItem: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(
                setup.menuBarNotched
                    ? "Your menu bar is full, so macOS is hiding \(setup.appName) behind the notch."
                    : "Your menu bar is full, so macOS is hiding \(setup.appName)."
            )
            .font(Ink.small.weight(.medium))
            .foregroundStyle(Ink.ink)
            Text("Hold ⌘ and drag a few icons out of the menu bar to make room. Or press ⌃⌘C to open its menu.")
                .font(Ink.small)
                .foregroundStyle(Ink.muted)
        }
        .frame(maxWidth: 470, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var connected: [AgentConnections.Agent] { setup.connections.agents.filter(\.connected) }
    private var issues: [AgentConnections.Agent] { setup.connections.agents.filter { !$0.connected } }

    private var names: [String] { connected.map(\.name) }

    private var headline: String {
        switch names.count {
        case 0: "\(setup.appName) is ready. No agent connected."
        case 1: "\(names[0]) is connected."
        default: "\(names.dropLast().joined(separator: ", ")) and \(names[names.count - 1]) are connected."
        }
    }

    /// Each agent's tag hangs from the window's top edge on its own cord, printed in one at a time.
    /// Every tag's place is kept from the start, so the row stays centred and no tag shifts sideways
    /// when the next one drops in.
    private var tags: some View {
        HStack(alignment: .top, spacing: 22) {
            ForEach(Array(connected.enumerated()), id: \.element.id) { index, agent in
                ZStack(alignment: .top) {
                    Color.clear.frame(width: HangingTag.width, height: HangingTag.height)
                    if index < printed {
                        HangingTag(
                            name: agent.name, tilt: HangingTag.tilts[index % HangingTag.tilts.count],
                            stamped: index < stamped
                        )
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
            }
        }
        .animation(.spring(response: 0.6, dampingFraction: 0.85), value: printed)
    }

    /// The tags drop in one by one; once they have settled, each is stamped "Ready" in turn.
    private func printTags() async {
        let count = connected.count
        guard printed < count || stamped < count else { return }
        printed = 0
        stamped = 0
        do {
            for next in 1...max(count, 1) {
                try await Task.sleep(for: next == 1 ? Timing.firstTag : Timing.nextTag)
                printed = next
            }
            try await Task.sleep(for: Timing.tagsSettle)
            for next in 1...max(count, 1) {
                stamped = next
                NSSound(named: "Pop")?.play()
                try await Task.sleep(for: Timing.nextTag)
            }
        } catch {
            return
        }
    }

    /// Looks for the menu bar item once the tags have landed, then every couple of seconds, so the
    /// user who makes room for it sees the ring find it.
    private func lookForMenuItem() async {
        do {
            try await Task.sleep(
                for: Timing.firstTag + Timing.nextTag * connected.count + Timing.tagsSettle)
            while !Task.isCancelled {
                setup.lookForMenuItem()
                try await Task.sleep(for: Timing.menuBarLook)
            }
        } catch {
            return
        }
    }

    private var missionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("“\(Self.mission)”")
                .font(Ink.display(18).italic())
                .foregroundStyle(Ink.ink)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("Paste it into a new chat.").font(Ink.small).foregroundStyle(Ink.muted)
                Spacer()
                Button(copied ? "Copied" : "Copy") { copy(Self.mission) }
                    .buttonStyle(QuietButtonStyle())
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Ink.card))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Ink.line))
    }

    private var unknownAgent: some View {
        HStack {
            Text("Using an agent we don’t know yet?").font(Ink.body).foregroundStyle(Ink.ink)
            Spacer()
            Button(copied ? "Copied" : "Copy one sentence for it") { copy(Self.sentence) }
                .buttonStyle(QuietButtonStyle())
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Ink.card))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Ink.line))
    }

    private var changes: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(setup.connections.agents) { agent in
                row(
                    agent.name,
                    agent.skill?.deletingLastPathComponent().path(percentEncoded: false) ?? "couldn’t write its folder")
            }
            row("The command", setup.connections.command?.path(percentEncoded: false) ?? "not on your PATH yet")
            if let config = setup.connections.codexConfig {
                // A marked section, so agents in Codex's sandbox can reach Front Desk.
                row("Codex sandbox", config.path(percentEncoded: false) + ", a Front Desk section")
            }
            row("Browser", "Native Messaging host for Chrome, Arc, Brave, Edge")
        }
        .padding(16)
        .frame(width: 440, alignment: .leading)
    }

    private func row(_ name: String, _ path: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).font(Ink.small.weight(.medium)).foregroundStyle(Ink.ink).frame(width: 96, alignment: .leading)
            Text(abbreviated(path)).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Ink.muted)
                .textSelection(.enabled)
        }
    }

    private func abbreviated(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
        return path.hasPrefix(home) ? "~/" + path.dropFirst(home.count) : path
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
    }
}
