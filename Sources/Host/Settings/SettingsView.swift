// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import SwiftUI
import Wire

/// Settings' one page: the switches, the agents setup connected and every path it wrote, the Stop
/// shortcut, the apps agents are kept out of, and the way out.
struct SettingsView: View {
    let model: HostModel
    let setup: Setup
    let actions: SettingsWindow.Actions
    @State private var copied: String?
    @State private var removing = false
    @State private var seeAll = false
    @AppStorage(AskNotices.settingKey) private var askNotifications = false
    @AppStorage(ShadowDisplay.enabledKey) private var shadowDisplayEnabled = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header
                section("Your Mac") {
                    Row {
                        Text("Open at login").font(Ink.body).foregroundStyle(Ink.ink)
                        Spacer()
                        Toggle(
                            "Open at login",
                            isOn: Binding(get: { setup.loginEnabled }, set: { setup.setOpenAtLogin($0) })
                        )
                        .toggleStyle(InkSwitch())
                    }
                    switchRow("Apps", "Agents click and type · Accessibility", .accessibility)
                    switchRow("Screen & live view", "Screenshots of the apps agents use", .screenRecording)
                    hiddenDisplay
                }
                section("Your browser", action: browserRefresh) { browser }
                section("Your agents", action: SectionAction(title: "Refresh") { setup.connectAgents() }) { agents }
                section("While agents work") {
                    Row {
                        Text("Stop shortcut").font(Ink.body).foregroundStyle(Ink.ink)
                        Spacer()
                        HStack(spacing: 4) { ForEach(["⌃", "⌘", "esc"], id: \.self) { MiniKeycap(symbol: $0) } }
                    }
                    Row {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Open the menu").font(Ink.body).foregroundStyle(Ink.ink)
                            Text("Works even when a full menu bar hides the icon.")
                                .font(Ink.small).foregroundStyle(Ink.muted)
                        }
                        Spacer()
                        HStack(spacing: 4) { ForEach(["⌃", "⌘", "C"], id: \.self) { MiniKeycap(symbol: $0) } }
                    }
                    Row {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Tell me when an agent needs me").font(Ink.body).foregroundStyle(Ink.ink)
                            Text("A notification when an agent's question waits 15 seconds. Its tile asks first.")
                                .font(Ink.small).foregroundStyle(Ink.muted)
                        }
                        Spacer()
                        Toggle("Tell me when an agent needs me", isOn: $askNotifications)
                            .toggleStyle(InkSwitch())
                            .onChange(of: askNotifications) { _, on in if on { actions.allowNotifications() } }
                    }
                }
                section("Keep agents out of") { keptOut }
                footer
            }
            .padding(.horizontal, 40)
            .padding(.top, 48)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.never)
        .background(Ink.paper)
        .onAppear { setup.refreshBrowsers() }
        .sheet(isPresented: $removing) { RemoveSheet(appName: setup.appName, actions: actions) }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            AppIcon(size: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(setup.appName).font(Ink.display(28)).foregroundStyle(Ink.ink)
                HStack(spacing: 10) {
                    Text("Version \(Self.version)").font(Ink.small).foregroundStyle(Ink.muted)
                    if actions.canCheckForUpdates() {
                        Button("Check for Updates…") { actions.checkForUpdates() }.buttonStyle(QuietButtonStyle())
                    }
                }
            }
        }
    }

    // Your Mac.

    private func switchRow(_ title: String, _ detail: String, _ permission: Permission) -> some View {
        Row {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Ink.body).foregroundStyle(Ink.ink)
                Text(detail).font(Ink.small).foregroundStyle(Ink.muted)
            }
            Spacer()
            if permission == .screenRecording && setup.limited {
                Button("Turn On") { setup.enableScreen() }.buttonStyle(InkButtonStyle())
            } else if model.switchesOff.contains(permission) {
                Button("Fix it") { actions.fix() }.buttonStyle(InkButtonStyle())
            } else {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Ink.accent)
                    Text("On").font(Ink.small.weight(.medium)).foregroundStyle(Ink.ink)
                }
            }
        }
    }

    // Your browser: live Chrome profiles connected through the extension.

    @ViewBuilder private var browser: some View {
        let target = setup.browserTarget
        if setup.browserProfiles.isEmpty {
            Row {
                VStack(alignment: .leading, spacing: 3) {
                    Text(target.name).font(Ink.body).foregroundStyle(Ink.ink)
                    Text("Not connected").font(Ink.small).foregroundStyle(Ink.muted)
                }
                Spacer()
                Button("Connect…") { setup.openBrowserSetup() }.buttonStyle(InkButtonStyle())
            }
        } else {
            ForEach(setup.browserProfiles, id: \.id) { profile in
                Row {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(profile.browser) · \(profile.profile)").font(Ink.body).foregroundStyle(Ink.ink)
                        Text(
                            profile.fileAccessAllowed
                                ? "\(profile.tabCount) tabs · uploads ready"
                                : "\(profile.tabCount) tabs · allow file URLs in Details for uploads"
                        )
                        .font(Ink.small).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Ink.accent)
                        Text("Connected").font(Ink.small.weight(.medium)).foregroundStyle(Ink.ink)
                    }
                }
            }
            Row {
                Button("Add another profile…") { setup.openBrowserSetup() }.buttonStyle(QuietButtonStyle())
                Spacer()
            }
        }
    }

    private var browserRefresh: SectionAction? {
        setup.browserProfiles.isEmpty ? nil : SectionAction(title: "Refresh") { setup.refreshBrowsers() }
    }

    // Your agents: every folder setup wrote, so a developer can see exactly what changed.

    @ViewBuilder private var agents: some View {
        ForEach(setup.connections.agents) { agent in
            Row {
                VStack(alignment: .leading, spacing: 4) {
                    AgentBadge(name: agent.name, size: 18).foregroundStyle(Ink.ink)
                    // The folder setup wrote, as the agent finds it.
                    Path(
                        text: agent.issue ?? agent.skill.map { Self.abbreviated($0.deletingLastPathComponent()) }
                            ?? "Couldn’t write its folder")
                }
                Spacer()
                Text(agent.connected ? "Connected" : "Check connection").font(Ink.small).foregroundStyle(Ink.muted)
            }
        }
        Row {
            VStack(alignment: .leading, spacing: 4) {
                Text("The command").font(Ink.body).foregroundStyle(Ink.ink)
                Path(text: setup.connections.command.map(Self.abbreviated) ?? "Not on your PATH yet")
            }
            Spacer()
            Text("computer").font(Ink.keys).foregroundStyle(Ink.muted)
        }
        if let config = setup.connections.codexConfig {
            Row {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Codex’s sandbox").font(Ink.body).foregroundStyle(Ink.ink)
                    Path(text: Self.abbreviated(config) + ", a Front Desk section")
                }
                Spacer()
                // On: Codex's default sandbox includes Front Desk. Otherwise the user's own choice
                // stands and the section waits to be picked.
                Text(setup.connections.codexSandboxOn ? "On" : "Added").font(Ink.small).foregroundStyle(Ink.muted)
            }
        }
        if setup.connections.agents.contains(where: { $0.name == "Codex" }) {
            Row {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Front Desk code mode in Codex").font(Ink.body).foregroundStyle(Ink.ink)
                    if setup.connections.codexMCPOn {
                        Path(text: "~/.codex/config.toml, front_desk")
                        Text("Restart Codex to load the connection.").font(Ink.small).foregroundStyle(Ink.muted)
                    } else if setup.codexMCPEnabled {
                        Text("Couldn’t add the connection.").font(Ink.small).foregroundStyle(Ink.muted)
                    }
                }
                Spacer()
                Toggle(
                    "Front Desk code mode in Codex",
                    isOn: Binding(get: { setup.codexMCPEnabled }, set: { setup.setCodexMCPEnabled($0) })
                )
                .toggleStyle(InkSwitch())
            }
        }
        Row {
            Text("Another agent?").font(Ink.body).foregroundStyle(Ink.ink)
            Spacer()
            Button(copied == "sentence" ? "Copied" : "Copy one sentence") { copy(ReadyView.sentence, "sentence") }
                .buttonStyle(QuietButtonStyle())
        }
    }

    /// Electron apps launched off-screen, so opening one never flashes over the user's work.
    @ViewBuilder private var hiddenDisplay: some View {
        Row {
            VStack(alignment: .leading, spacing: 3) {
                Text("Hidden display for Electron apps").font(Ink.body).foregroundStyle(Ink.ink)
                Text("Opens apps like Slack or Notion off-screen so they never flash over your work.")
                    .font(Ink.small).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Toggle("Hidden display for Electron apps", isOn: $shadowDisplayEnabled)
                .toggleStyle(InkSwitch())
                .onChange(of: shadowDisplayEnabled) { _, on in actions.setShadowDisplay(on) }
        }
        if actions.isShadowDisplayActive() {
            Row(indent: true) {
                Text("Hidden display in use").font(Ink.small).foregroundStyle(Ink.muted)
                Spacer()
                Button("Remove now") { actions.tearDownShadowDisplay() }.buttonStyle(QuietButtonStyle())
            }
        }
    }

    // Keep agents out of: always, by default (each can be let in), and the user's own additions.

    @ViewBuilder private var keptOut: some View {
        if model.protectionUnreadable {
            Row {
                Text("Your choices couldn’t be read, so the defaults apply.").font(Ink.small).foregroundStyle(
                    Ink.accent)
            }
        }
        Row {
            VStack(alignment: .leading, spacing: 4) {
                Text("Always").font(Ink.body).foregroundStyle(Ink.ink)
                Text("macOS security prompts · \(setup.appName)")
                    .font(Ink.small).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("See all") { seeAll.toggle() }
                .buttonStyle(QuietButtonStyle())
                .popover(isPresented: $seeAll, arrowEdge: .bottom) {
                    Text(ProtectedApps.builtIn.map(\.name).joined(separator: ", "))
                        .font(Ink.small).foregroundStyle(Ink.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 320, alignment: .leading)
                        .padding(14)
                }
        }
        Row { Text("By default").font(Ink.body).foregroundStyle(Ink.ink) }
        ForEach(ProtectedApps.byDefault) { listing in
            Row(indent: true) {
                Text(listing.name).font(Ink.small).foregroundStyle(Ink.ink)
                Spacer()
                Toggle(
                    "Keep agents out of \(listing.name)",
                    isOn: Binding(
                        get: { !model.protection.choices.allowed.contains(listing.id) },
                        set: { actions.setKeptOut(listing.id, $0) })
                )
                .toggleStyle(InkSwitch())
            }
        }
        Row { Text("Also").font(Ink.body).foregroundStyle(Ink.ink) }
        ForEach(model.protection.choices.added, id: \.bundleID) { app in
            Row(indent: true) {
                Text(app.name).font(Ink.small).foregroundStyle(Ink.ink)
                Spacer()
                Button("Let in") { actions.removeApp(app.bundleID) }.buttonStyle(QuietButtonStyle())
            }
        }
        Row(indent: true) {
            Button("Add an app…") { actions.addApp() }.buttonStyle(QuietButtonStyle())
            Spacer()
        }
    }

    private var footer: some View {
        HStack {
            Button(copied == "report" ? "Copied" : "Copy a report") {
                actions.copyReport()
                copied = "report"
            }
            .buttonStyle(QuietButtonStyle())
            Spacer()
            Button("Remove \(setup.appName)…") { removing = true }
                .buttonStyle(QuietButtonStyle())
        }
        .padding(.horizontal, 4)
    }

    /// A titled card of rows, with an optional quiet action beside the title.
    private func section(
        _ title: String, action: SectionAction? = nil, @ViewBuilder rows: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title.uppercased())
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(1.2)
                    .foregroundStyle(Ink.muted)
                Spacer()
                if let action {
                    Button(action.title, action: action.run).buttonStyle(QuietButtonStyle())
                }
            }
            .padding(.horizontal, 4)
            // Every row draws a hairline above itself; the card's top edge hides the first one, so
            // hairlines sit only between rows.
            VStack(alignment: .leading, spacing: 0) { rows() }
                .padding(.top, -1)
                .clipped()
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Ink.card))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Ink.line))
        }
    }

    private func copy(_ text: String, _ what: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = what
    }

    static var version: String {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return build.map { "\(ProductVersion.current) (\($0))" } ?? ProductVersion.current
    }

    static func abbreviated(_ url: URL) -> String {
        var path = url.path(percentEncoded: false)
        if path.count > 1, path.hasSuffix("/") { path.removeLast() }
        let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
        return path.hasPrefix(home) ? "~/" + path.dropFirst(home.count) : path
    }
}

/// One row of a section, with a hairline above it that its section hides on the first row.
private struct Row<Content: View>: View {
    var indent = false
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .center, spacing: 12) { content }
            .padding(.leading, indent ? 30 : 16)
            .padding(.trailing, 16)
            .padding(.vertical, indent ? 7 : 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1).padding(.leading, 16) }
    }
}

/// A quiet action beside a section's title, such as Refresh.
private struct SectionAction {
    let title: String
    let run: @MainActor () -> Void
}

/// A path setup wrote, selectable so it can be copied.
private struct Path: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Ink.muted).textSelection(.enabled)
    }
}

/// "Remove Front Desk…": what goes, said plainly, then the one line that it is gone.
struct RemoveSheet: View {
    let appName: String
    let actions: SettingsWindow.Actions
    @Environment(\.dismiss) private var dismiss
    @State var left: [String]? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let left {
                Text.headline("\(appName) is ", italic: "gone", ".")
                    .font(Ink.display(24)).foregroundStyle(Ink.ink)
                Text("If it still shows in System Settings, it disappears after a restart.")
                    .font(Ink.body).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                if !left.isEmpty {
                    Text("These stayed, because they hold something else:\n" + left.joined(separator: "\n"))
                        .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Ink.muted)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    Button("Done") { actions.quit() }.buttonStyle(InkButtonStyle()).keyboardShortcut(.defaultAction)
                }
            } else {
                Text("Remove \(appName)?").font(Ink.display(24)).foregroundStyle(Ink.ink)
                Text(
                    LocalizedStringKey(
                        "This removes \(appName) and everything it added to your Mac: the skills it gave your agents, "
                            + "the `computer` command, its settings and caches. Agents won’t be able to use your apps.")
                )
                .font(Ink.body).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 16) {
                    Spacer()
                    Button("Cancel") { dismiss() }.buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
                    Button("Remove") { left = actions.remove() }.buttonStyle(InkButtonStyle())
                }
            }
        }
        .padding(28)
        .frame(width: 440)
        .background(Ink.paper)
    }
}
