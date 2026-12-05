// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import SwiftUI

/// Settings' Privacy tab: the apps agents are kept out of (always, by default with a way to let
/// each in, and the user's own additions), then the report and the way out.
struct PrivacySettings: View {
    let model: HostModel
    let setup: Setup
    let actions: SettingsWindow.Actions
    @State private var removing = false
    @State private var seeAll = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSection(title: "Keep agents out of") { keptOut }
            SettingsSection(title: "Your additions") { added }
            SettingsSection(title: "Support") {
                SettingsRow {
                    RowLabel(title: "Diagnostic report", detail: "Copies what helps us fix a problem. Nothing is sent.")
                    Spacer()
                    Button(copied ? "Copied" : "Copy report") {
                        actions.copyReport()
                        copied = true
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
                SettingsRow {
                    RowLabel(
                        title: "Remove \(setup.appName)",
                        detail: "Removes the app and everything it added to your Mac.")
                    Spacer()
                    Button("Remove…") { removing = true }.buttonStyle(SecondaryButtonStyle())
                }
            }
        }
        .sheet(isPresented: $removing) { RemoveSheet(appName: setup.appName, actions: actions) }
    }

    @ViewBuilder private var keptOut: some View {
        if model.protectionUnreadable {
            SettingsRow {
                Label("Your choices couldn’t be read, so the defaults apply.", systemImage: "exclamationmark.circle")
                    .font(.system(size: 12)).foregroundStyle(Ink.ink)
            }
        }
        SettingsRow {
            RowLabel(title: "Always", detail: "macOS security prompts · \(setup.appName)")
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
        SettingsRow { RowLabel(title: "By default", detail: "Turn one off to let agents in.") }
        ForEach(ProtectedApps.byDefault) { listing in
            SettingsRow(indent: true) {
                Text(listing.name).font(.system(size: 12.5)).foregroundStyle(Ink.ink)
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
    }

    @ViewBuilder private var added: some View {
        ForEach(model.protection.choices.added, id: \.bundleID) { app in
            SettingsRow {
                Text(app.name).font(.system(size: 13)).foregroundStyle(Ink.ink)
                Spacer()
                Button("Let in") { actions.removeApp(app.bundleID) }.buttonStyle(QuietButtonStyle())
            }
        }
        SettingsRow {
            Button {
                actions.addApp()
            } label: {
                Label("Add an app…", systemImage: "plus")
            }
            .buttonStyle(QuietButtonStyle())
            Spacer()
        }
    }
}
