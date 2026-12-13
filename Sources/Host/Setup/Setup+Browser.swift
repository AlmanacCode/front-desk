// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import Foundation
import Wire

/// Browser setup actions, installed Chromium browser detection, live refresh, and test previews
/// kept separate from `Setup.swift` so both stay focused and under the line budget.
extension Setup {
    struct BrowserTarget: Equatable {
        let name: String
        let bundleID: String
        let extensionsURL: String
        let appURL: URL?
    }

    private static let supportedBrowsers: [(name: String, bundleID: String, extensionsURL: String)] = [
        ("Chrome", "com.google.Chrome", "chrome://extensions"),
        ("Arc", "company.thebrowser.Browser", "arc://extensions"),
        ("Brave", "com.brave.Browser", "brave://extensions"),
        ("Edge", "com.microsoft.edgemac", "edge://extensions"),
        ("Chrome Beta", "com.google.Chrome.beta", "chrome://extensions"),
        ("Chrome Canary", "com.google.Chrome.canary", "chrome://extensions"),
        ("Vivaldi", "com.vivaldi.Vivaldi", "vivaldi://extensions"),
        ("Chromium", "org.chromium.Chromium", "chrome://extensions"),
    ]

    /// Best Chromium browser on this Mac: prefers an already-running one, then the default web
    /// browser if Chromium-based, then the first installed supported browser.
    var browserTarget: BrowserTarget {
        let workspace = NSWorkspace.shared
        let runningIDs = Set(workspace.runningApplications.compactMap(\.bundleIdentifier))
        if let running = Self.supportedBrowsers.first(where: { runningIDs.contains($0.bundleID) }) {
            return BrowserTarget(
                name: running.name, bundleID: running.bundleID, extensionsURL: running.extensionsURL,
                appURL: workspace.urlForApplication(withBundleIdentifier: running.bundleID))
        }
        if let https = URL(string: "https://example.com"),
            let defaultApp = workspace.urlForApplication(toOpen: https),
            let defaultID = Bundle(url: defaultApp)?.bundleIdentifier,
            let match = Self.supportedBrowsers.first(where: { $0.bundleID == defaultID })
        {
            return BrowserTarget(
                name: match.name, bundleID: match.bundleID, extensionsURL: match.extensionsURL, appURL: defaultApp)
        }
        for candidate in Self.supportedBrowsers {
            if let url = workspace.urlForApplication(withBundleIdentifier: candidate.bundleID) {
                return BrowserTarget(
                    name: candidate.name, bundleID: candidate.bundleID, extensionsURL: candidate.extensionsURL,
                    appURL: url)
            }
        }
        return BrowserTarget(
            name: "Chrome", bundleID: "com.google.Chrome", extensionsURL: "chrome://extensions", appURL: nil)
    }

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

    /// Brings the user's Chromium browser forward, copies its extensions URL so pasting into the
    /// address bar works immediately even if the browser was already running, and reveals the
    /// bundled `Extension` folder in Finder so they can drag-and-drop it straight in.
    func openBrowserInstall(profile: ChromeProfile?) -> Bool {
        let target = browserTarget
        guard let appURL = target.appURL else { return false }
        let config = NSWorkspace.OpenConfiguration()
        if let profile {
            // A running Chrome ignores launch arguments on ordinary activation.
            // Chrome forwards a second launch to the existing browser process.
            guard target.bundleID == "com.google.Chrome",
                ChromeProfile.read().contains(where: { $0.id == profile.id && $0.name == profile.name })
            else { return false }
            config.createsNewApplicationInstance = true
            config.arguments = ["--profile-directory=\(profile.id)", target.extensionsURL]
        } else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(target.extensionsURL, forType: .string)
            config.arguments = [target.extensionsURL]
        }
        NSWorkspace.shared.openApplication(at: appURL, configuration: config)
        if let folder = extensionFolder {
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        }
        return true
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
