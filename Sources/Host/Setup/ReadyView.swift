// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import SwiftUI

/// The last screen: the agents setup found, each on its own chip, and the first thing to ask.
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
        StepPage(step: .ready) {
            VStack(spacing: 0) {
                if connected.isEmpty {
                    IconBadge(symbol: "person.crop.circle.badge.questionmark", tint: Ink.muted)
                        .padding(.top, 22)
                } else {
                    chips.padding(.top, 22)
                }
                Text("You’re all set.")
                    .font(Ink.display(22))
                    .tracking(-0.4)
                    .foregroundStyle(Ink.ink)
                    .padding(.top, 18)
                Text(subtitle)
                    .font(Ink.body)
                    .foregroundStyle(Ink.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                status.padding(.top, 14)
                Group {
                    if connected.isEmpty { unknownAgent } else { missionCard }
                }
                .padding(.top, 20)
                if !issues.isEmpty { issueList.padding(.top, 10) }
                Spacer(minLength: 12)
                bottomBar
            }
            .padding(.horizontal, 44)
            .padding(.bottom, 24)
        }
        .task(id: setup.connections) { await printTags() }
        .task { await lookForMenuItem() }
    }

    private var subtitle: String {
        switch names.count {
        case 0: "\(setup.appName) is ready. No agent is connected yet."
        case 1: "\(names[0]) can now use your Mac."
        default: "\(names.dropLast().joined(separator: ", ")) and \(names[names.count - 1]) can now use your Mac."
        }
    }

    /// One quiet row under the headline: the browser if it is connected, and the way to the menu.
    private var status: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                if let browser = setup.browserProfiles.first?.browser {
                    StatusDot(text: "\(browser) connected")
                    Rectangle().fill(Ink.line).frame(width: 1, height: 12)
                }
                HStack(spacing: 6) {
                    Text(menuWords).font(Ink.small).foregroundStyle(Ink.muted)
                    menuKeys
                }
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
        default: "Menu shortcut"
        }
    }

    private var issueList: some View {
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
    }

    private var bottomBar: some View {
        HStack(alignment: .center, spacing: 20) {
            HStack(spacing: 8) {
                Toggle(
                    "Open at login",
                    isOn: Binding(get: { setup.loginEnabled }, set: { setup.setOpenAtLogin($0) })
                )
                .toggleStyle(InkSwitch())
                Text("Open at login").font(.system(size: 13)).foregroundStyle(Ink.ink)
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
        .padding(.top, 16)
        .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1).padding(.horizontal, -44) }
    }

    private var menuKeys: some View {
        HStack(spacing: 3) { ForEach(["⌃", "⌘", "C"], id: \.self) { MiniKeycap(symbol: $0) } }
    }

    private var connected: [AgentConnections.Agent] { setup.connections.agents.filter(\.connected) }
    private var issues: [AgentConnections.Agent] { setup.connections.agents.filter { !$0.connected } }

    private var names: [String] { connected.map(\.name) }

    /// Each agent's chip fades in one at a time, its dot lighting green once it settles. Every
    /// chip's place is kept from the start, so the row stays centred and nothing shifts sideways.
    private var chips: some View {
        HStack(spacing: 10) {
            ForEach(Array(connected.enumerated()), id: \.element.id) { index, agent in
                AgentChip(name: agent.name, ready: index < stamped)
                    .opacity(index < printed ? 1 : 0)
                    .offset(y: index < printed ? 0 : 6)
            }
        }
        .animation(.easeOut(duration: 0.35), value: printed)
        .animation(.easeOut(duration: 0.2), value: stamped)
    }

    /// The chips appear one by one; once they have settled, each one's dot lights in turn.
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
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Try asking your agent")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Ink.muted)
                Text(prompt)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Ink.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
            Button {
                copy(prompt)
            } label: {
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: 560)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Ink.card)
                .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
        )
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Ink.line))
    }

    private var unknownAgent: some View {
        HStack(spacing: 16) {
            Text("Using an agent we don’t know yet?").font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Ink.ink)
            Spacer(minLength: 0)
            Button(copied ? "Copied" : "Copy one sentence for it") { copy(Self.sentence) }
                .buttonStyle(SecondaryButtonStyle())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: 560)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Ink.card)
                .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
        )
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Ink.line))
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

/// An agent on the last screen: its icon, its name, and a dot that lights green once it is ready.
private struct AgentChip: View {
    let name: String
    let ready: Bool

    var body: some View {
        HStack(spacing: 8) {
            AgentMark(name: name, size: 20)
            Text(name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Ink.ink)
                .lineLimit(1)
            Circle()
                .fill(ready ? Ink.success : Ink.muted.opacity(0.35))
                .frame(width: 6, height: 6)
        }
        .padding(.leading, 10)
        .padding(.trailing, 12)
        .frame(height: 38)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Ink.card)
                .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
        )
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Ink.line))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ready ? "\(name), ready" : name)
    }
}
