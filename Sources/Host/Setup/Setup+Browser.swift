// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import Foundation
import Wire

/// Browser setup actions, live refresh, and test previews kept separate from `Setup.swift` so both
/// stay focused and under the line budget.
extension Setup {
    /// Bundled Chrome extension folder (`Contents/Resources/Extension`).
    var extensionFolder: URL? {
        let bundled = Bundle.main.bundleURL.appending(path: "Contents/Resources/Extension", directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: bundled.appending(path: "manifest.json").path(percentEncoded: false))
        {
            return bundled
        }
        return nil
    }

    var browserConnected: Bool { !browserProfiles.isEmpty }

    func refreshBrowsers() {
        let reader = readBrowsers
        Task { [weak self] in
            let profiles = await reader()
            self?.browserProfiles = profiles
        }
    }

    /// Opens `chrome://extensions` in Google Chrome and reveals the bundled `Extension` folder in
    /// Finder so a person can drag-and-drop it straight onto Chrome with zero path typing.
    func openBrowserInstall() {
        let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome")
        if let chrome {
            let config = NSWorkspace.OpenConfiguration()
            config.arguments = ["chrome://extensions"]
            NSWorkspace.shared.openApplication(at: chrome, configuration: config)
        }
        if let folder = extensionFolder {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(folder.path(percentEncoded: false), forType: .string)
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        }
    }

    func copyExtensionPath() {
        guard let folder = extensionFolder else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(folder.path(percentEncoded: false), forType: .string)
    }

    /// Opens the browser step directly from Settings.
    func openBrowserSetup() {
        refreshBrowsers()
        screen = .browser
        presentWindow()
    }

    func finishBrowserStep(skipped: Bool) {
        if skipped { UserDefaults.standard.set(true, forKey: "setupBrowserLater") }
        finishBrowserTransition()
    }
}

#if DEBUG
    extension Setup {
        /// Setup held on one screen, for drawing every screen in tests: the switches themselves
        /// can only be turned on by a person.
        static func preview(
            screen: Screen, mode: Mode = .firstRun, current: Permission = .accessibility,
            phase: Phase = .announce(at: nil), stamps: Set<Permission> = [], agents: [String] = [],
            practice: PracticeRun? = nil, target: SettingsRowFinder.Target? = nil, menuItemSeen: Bool? = true,
            notched: Bool = true, browserProfiles: [BrowserProfileInfo] = []
        ) -> Setup {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let setup = Setup(
                supportDirectory: URL(filePath: NSTemporaryDirectory()), appName: "Front Desk")
            setup.installed = true
            setup.screen = screen
            setup.mode = mode
            setup.current = current
            setup.phase = phase
            setup.stamps = stamps
            setup.practice = practice
            setup.target = target
            setup.connections = AgentConnections.Result(
                agents: agents.map {
                    AgentConnections.Agent(
                        name: $0,
                        skill: AgentConnections.skillFolder(for: $0, home: home)?.appending(path: "SKILL.md"))
                },
                command: home.appending(path: ".local/bin/computer"),
                codexConfig: agents.contains("Codex") ? home.appending(path: ".codex/config.toml") : nil)
            setup.tagsPrinted = agents.count
            setup.menuItemSeen = menuItemSeen
            setup.menuBarNotched = notched
            setup.browserProfiles = browserProfiles
            return setup
        }
    }
#endif
