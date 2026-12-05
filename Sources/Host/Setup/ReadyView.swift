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
    /// The first ask once the browser is connected too: one task that crosses both.
    static func browserMission(_ browser: String) -> String {
        "Look up tomorrow’s weather in \(browser) and put it in a new note."
    }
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
                .padding(.top, connected.isEmpty ? 46 : 16)
            status.padding(.top, 8)
            if connected.isEmpty {
                unknownAgent.padding(.top, 18)
            } else {
                missionCard.padding(.top, 16)
            }
            if !issues.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(issues) { agent in
                                Text("\(agent.name): \(agent.issue ?? "Check the skill files.")")
                            }
                        }
                        .font(Ink.small)
                        .foregroundStyle(Ink.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 40)
                    Button("Retry") { setup.connectAgents() }.buttonStyle(QuietButtonStyle())
                }
                .padding(.top, 10)
            }
            Spacer(minLength: 16)
            bottomBar
        }
        .padding(.horizontal, 44)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The window's content runs under its transparent title bar; the tags hang from the very top.
        .ignoresSafeArea(.container, edges: .top)
        .task(id: setup.connections) { await printTags() }
        .task { await lookForMenuItem() }
    }

    /// One quiet line under the headline: the browser if it is connected, and the way to the menu.
    private var status: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let browser = setup.browserProfiles.first?.browser {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.accent)
                    Text("\(browser) connected").font(Ink.small).foregroundStyle(Ink.ink)
                    Text("·").font(Ink.small).foregroundStyle(Ink.muted)
                }
                Text(menuWords).font(Ink.small).foregroundStyle(Ink.muted)
                menuKeys
            }
            if setup.limited {
                Text("Screen access is off, so agents work without screenshots.")
                    .font(Ink.small).foregroundStyle(Ink.muted)
            }
        }
    }

    /// A full menu bar hides the item; the shortcut is the way in that needs no icon.
    private var menuWords: String {
        switch setup.menuItemSeen {
        case false?:
            setup.menuBarNotched
                ? "The menu bar is full, so its icon hides behind the notch. Its menu:"
                : "The menu bar is full, so its icon is hidden. Its menu:"
        default: "Its menu, from anywhere:"
        }
    }

    private var bottomBar: some View {
        HStack(alignment: .center, spacing: 20) {
            HStack(spacing: 8) {
                Toggle(
                    "Open at login",
                    isOn: Binding(get: { setup.loginEnabled }, set: { setup.setOpenAtLogin($0) })
                )
                .toggleStyle(InkSwitch())
                Text("Open at login").font(Ink.small).foregroundStyle(Ink.ink)
            }
            .help(
                setup.loginAttempted && !setup.loginEnabled
                    ? "macOS did not turn on Open at Login." : "Opens quietly in the menu bar.")
            Button("What setup added") { showsChanges.toggle() }
                .buttonStyle(QuietButtonStyle())
                .popover(isPresented: $showsChanges, arrowEdge: .bottom) { changes }
            Spacer()
            Button("Done") { setup.done() }
                .buttonStyle(InkButtonStyle())
                .keyboardShortcut(.defaultAction)
        }
    }

    private var menuKeys: some View {
        HStack(spacing: 3) { ForEach(["⌃", "⌘", "C"], id: \.self) { MiniKeycap(symbol: $0) } }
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

    private var prompt: String { setup.browserProfiles.first.map { Self.browserMission($0.browser) } ?? Self.mission }

    private var missionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("“\(prompt)”")
                .font(Ink.display(18).italic())
                .foregroundStyle(Ink.ink)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("Paste it into a new chat.").font(Ink.small).foregroundStyle(Ink.muted)
                Spacer()
                Button(copied ? "Copied" : "Copy") { copy(prompt) }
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
