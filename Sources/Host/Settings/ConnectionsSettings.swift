// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import SwiftUI

/// Settings' Connections tab: the browser profiles connected through the extension, and the agents
/// setup connected with every folder it wrote, so a developer can see exactly what changed.
struct ConnectionsSettings: View {
    let setup: Setup
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSection(title: "Browser", action: browserRefresh) { browser }
            SettingsSection(
                title: "Agents", action: SectionAction(title: "Refresh") { setup.connectAgents() }
            ) { agents }
        }
        .onAppear { setup.refreshBrowsers() }
    }

    @ViewBuilder private var browser: some View {
        let target = setup.browserTarget
        if setup.browserProfiles.isEmpty {
            SettingsRow {
                RowLabel(title: target.name, detail: "Not connected")
                Spacer()
                Button("Connect…") { setup.openBrowserSetup() }.buttonStyle(SecondaryButtonStyle())
            }
        } else {
            ForEach(setup.browserProfiles, id: \.id) { profile in
                SettingsRow {
                    RowLabel(
                        title: "\(profile.browser) · \(profile.profile)",
                        detail: profile.fileAccessAllowed
                            ? "\(profile.tabCount) tabs · uploads ready"
                            : "\(profile.tabCount) tabs · allow file URLs in Details for uploads")
                    Spacer()
                    StatusDot(text: "Connected")
                }
            }
            SettingsRow {
                Button("Add another profile…") { setup.openBrowserSetup() }.buttonStyle(QuietButtonStyle())
                Spacer()
            }
        }
    }

    private var browserRefresh: SectionAction? {
        setup.browserProfiles.isEmpty ? nil : SectionAction(title: "Refresh") { setup.refreshBrowsers() }
    }

    @ViewBuilder private var agents: some View {
        ForEach(setup.connections.agents) { agent in
            SettingsRow {
                VStack(alignment: .leading, spacing: 3) {
                    AgentBadge(name: agent.name, size: 16, font: .system(size: 13)).foregroundStyle(Ink.ink)
                    // The folder setup wrote, as the agent finds it.
                    SettingsPath(
                        text: agent.issue ?? agent.skill.map {
                            SettingsView.abbreviated($0.deletingLastPathComponent())
                        }
                            ?? "Couldn’t write its folder")
                }
                Spacer()
                StatusDot(text: agent.connected ? "Connected" : "Check connection", on: agent.connected)
            }
        }
        SettingsRow {
            VStack(alignment: .leading, spacing: 3) {
                Text("The command").font(.system(size: 13)).foregroundStyle(Ink.ink)
                SettingsPath(text: setup.connections.command.map(SettingsView.abbreviated) ?? "Not on your PATH yet")
            }
            Spacer()
            Text("computer").font(Ink.keys).foregroundStyle(Ink.muted)
        }
        if let config = setup.connections.codexConfig {
            SettingsRow {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Codex’s sandbox").font(.system(size: 13)).foregroundStyle(Ink.ink)
                    SettingsPath(text: SettingsView.abbreviated(config) + ", a Front Desk section")
                }
                Spacer()
                // On: Codex's default sandbox includes Front Desk. Otherwise the user's own choice
                // stands and the section waits to be picked.
                Text(setup.connections.codexSandboxOn ? "On" : "Added").font(.system(size: 12)).foregroundStyle(
                    Ink.muted)
            }
        }
        if setup.connections.agents.contains(where: { $0.name == "Codex" }) {
            SettingsRow {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Front Desk code mode in Codex").font(.system(size: 13)).foregroundStyle(Ink.ink)
                    if setup.connections.codexMCPOn {
                        SettingsPath(text: "~/.codex/config.toml, front_desk")
                        Text("Restart Codex to load the connection.").font(.system(size: 11.5))
                            .foregroundStyle(Ink.muted)
                    } else if setup.codexMCPEnabled {
                        Text("Couldn’t add the connection.").font(.system(size: 11.5)).foregroundStyle(Ink.muted)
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
        SettingsRow {
            RowLabel(title: "Another agent?", detail: "Paste one sentence into its instructions.")
            Spacer()
            Button(copied ? "Copied" : "Copy sentence") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(ReadyView.sentence, forType: .string)
                copied = true
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }
}
