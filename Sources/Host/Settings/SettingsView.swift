// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import SwiftUI
import Wire

/// Settings: a compact header with three tabs. General holds the switches and shortcuts,
/// Connections the browser and agents setup connected with every path it wrote, Privacy the apps
/// agents are kept out of and the way out.
struct SettingsView: View {
    enum Tab: String, CaseIterable {
        case general = "General"
        case connections = "Connections"
        case privacy = "Privacy"
    }

    let model: HostModel
    let setup: Setup
    let actions: SettingsWindow.Actions
    @State private var tab: Tab
    @AppStorage(AskNotices.settingKey) private var askNotifications = false
    @AppStorage(ShadowDisplay.enabledKey) private var shadowDisplayEnabled = true

    init(model: HostModel, setup: Setup, actions: SettingsWindow.Actions, initialTab: Tab = .general) {
        self.model = model
        self.setup = setup
        self.actions = actions
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                AppIcon(size: 28)
                Text(setup.appName).font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.ink)
                Spacer()
                TabSwitcher(selection: $tab)
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 14)
            Rectangle().fill(Ink.line).frame(height: 1)
            ScrollView {
                Group {
                    switch tab {
                    case .general: general
                    case .connections: ConnectionsSettings(setup: setup)
                    case .privacy: PrivacySettings(model: model, setup: setup, actions: actions)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
            .scrollIndicators(.automatic)
        }
        .background(Ink.paper)
    }

    // General.

    private var general: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSection(title: "System") {
                SettingsRow {
                    RowLabel(title: "Open at login", detail: "Opens quietly in the menu bar.")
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
            SettingsSection(title: "Shortcuts") {
                SettingsRow {
                    RowLabel(title: "Stop all agents", detail: "Works from any app.")
                    Spacer()
                    Shortcut(keys: ["⌃", "⌘", "esc"])
                }
                SettingsRow {
                    RowLabel(title: "Open the menu", detail: "Works even when a full menu bar hides the icon.")
                    Spacer()
                    Shortcut(keys: ["⌃", "⌘", "C"])
                }
            }
            SettingsSection(title: "Notifications") {
                SettingsRow {
                    RowLabel(
                        title: "Tell me when an agent needs me",
                        detail: "When an agent's question waits 15 seconds. Its tile asks first.")
                    Spacer()
                    Toggle("Tell me when an agent needs me", isOn: $askNotifications)
                        .toggleStyle(InkSwitch())
                        .onChange(of: askNotifications) { _, on in if on { actions.allowNotifications() } }
                }
            }
            SettingsSection(title: "Updates") {
                SettingsRow {
                    RowLabel(title: "Version \(Self.version)")
                    Spacer()
                    if actions.canCheckForUpdates() {
                        Button("Check for Updates…") { actions.checkForUpdates() }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                }
            }
        }
    }

    private func switchRow(_ title: String, _ detail: String, _ permission: Permission) -> some View {
        SettingsRow {
            RowLabel(title: title, detail: detail)
            Spacer()
            if permission == .screenRecording && setup.limited {
                Button("Turn On") { setup.enableScreen() }.buttonStyle(SecondaryButtonStyle())
            } else if model.switchesOff.contains(permission) {
                Button("Fix it") { actions.fix() }.buttonStyle(SecondaryButtonStyle())
            } else {
                StatusDot(text: "On")
            }
        }
    }

    /// Electron apps launched off-screen, so opening one never flashes over the user's work.
    @ViewBuilder private var hiddenDisplay: some View {
        SettingsRow {
            RowLabel(
                title: "Hidden display for Electron apps",
                detail: "Opens apps like Slack off-screen, so they never flash over your work.")
            Spacer()
            Toggle("Hidden display for Electron apps", isOn: $shadowDisplayEnabled)
                .toggleStyle(InkSwitch())
                .onChange(of: shadowDisplayEnabled) { _, on in actions.setShadowDisplay(on) }
        }
        if actions.isShadowDisplayActive() {
            SettingsRow(indent: true) {
                Text("Hidden display in use").font(.system(size: 12)).foregroundStyle(Ink.muted)
                Spacer()
                Button("Remove now") { actions.tearDownShadowDisplay() }.buttonStyle(QuietButtonStyle())
            }
        }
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

/// Settings' three tabs as one segmented control: a neutral track, the chosen tab raised on it.
private struct TabSwitcher: View {
    @Binding var selection: SettingsView.Tab
    @Namespace private var raised

    var body: some View {
        HStack(spacing: 2) {
            ForEach(SettingsView.Tab.allCases, id: \.self) { tab in
                Button {
                    selection = tab
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selection == tab ? Ink.ink : Ink.muted)
                        .padding(.horizontal, 12)
                        .frame(height: 24)
                        .background {
                            if selection == tab {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Ink.card)
                                    .shadow(color: .black.opacity(0.1), radius: 1, y: 0.5)
                                    .matchedGeometryEffect(id: "tab", in: raised)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Ink.ink.opacity(0.06)))
        .animation(.spring(response: 0.25, dampingFraction: 0.85), value: selection)
    }
}
