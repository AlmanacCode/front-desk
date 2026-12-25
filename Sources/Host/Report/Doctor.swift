// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import ApplicationServices
import Core
import Foundation
import Wire

/// Finds out what is missing, for `computer doctor` and the menu's "Copy a report". Never fails:
/// every check that cannot answer is reported as not ready.
struct Doctor: Sendable {
    let engine: any Engine
    let bundleID: String
    var bundle: URL? = nil
    /// The Stop shortcut, the activity tap, the keyboard and the Mac's state, read fresh for each
    /// report.
    let safety: @Sendable () async -> SafetyStatus
    var facts: @Sendable () async -> SetupDecision.Facts? = { nil }
    var permissionStatus: @Sendable () -> [PermissionStatus] = { Permissions.status() }
    var browserProfiles: (@Sendable () async -> [BrowserProfileInfo])? = nil

    func report(deadline: Deadline, commandOnPath: String? = nil) async -> DoctorReport {
        let permissions = permissionStatus()
        let installed = bundle.map { InstalledApp.isAllowed($0) } ?? true
        let copy = bundle?.resolvingSymlinksInPath()
        let expected = copy?.appending(path: "Contents/Helpers/computer").path
        let resolved = commandOnPath.flatMap { $0.isEmpty ? nil : URL(filePath: $0).resolvingSymlinksInPath().path }
        let wrongCommand = resolved != nil && expected != nil && resolved != expected
        let setup =
            await facts()
            ?? .init(
                installed: installed,
                live: Dictionary(uniqueKeysWithValues: permissions.map { ($0.permission, $0.granted) }))
        let decision = SetupDecision(setup)
        let engineStatus: EngineStatus
        do {
            let health = try await engine.health(deadline: deadline)
            engineStatus = EngineStatus(
                state: health.attributedToHost ? .ready : .attributedElsewhere,
                version: health.version,
                commit: health.commit)
        } catch {
            Log.engine.error("The engine did not report its health: \(String(describing: error), privacy: .public)")
            engineStatus = EngineStatus(state: .unavailable)
        }
        let safety = await safety()
        let browsers: [BrowserProfileInfo]? =
            if let browserProfiles { await browserProfiles() } else { nil }
        // Keep Chrome's local names and account details out of agent reports.
        let missing =
            browsers != nil
            && ChromeProfile.read().prefix(8).contains {
                $0.lastActive && $0.missingExtension()
            }
        let host = Software(name: Product.name, version: ProductVersion.current)
        let macOS = Self.macOSVersion
        return DoctorReport(
            host: host,
            bundleID: bundleID,
            macOS: macOS,
            permissions: permissions,
            engine: engineStatus,
            safety: safety,
            output: Self.text(
                host: host, bundleID: bundleID, macOS: macOS, permissions: permissions, engine: engineStatus,
                safety: safety, step: decision.step, path: copy?.path, command: commandOnPath, resolved: resolved,
                limited: !decision.allowsScreen, wrongCommand: wrongCommand, browserProfiles: browsers,
                chromeProfileMissing: missing, carried: bundle.map(InstalledApp.isCarried) ?? false),
            setupBlocked: wrongCommand || !decision.allowsApps)
    }

    /// The report in plain words. Agents read it and repeat it to the user, so it names switches by
    /// what they let agents do, with macOS's own name in brackets for finding them. ✗ marks what
    /// keeps agents from working; ! marks what stops only some of their work, for now.
    static func text(
        host: Software, bundleID: String, macOS: String, permissions: [PermissionStatus], engine: EngineStatus,
        safety: SafetyStatus, step: SetupDecision.Step? = nil, path: String? = nil,
        command: String? = nil, resolved: String? = nil, limited: Bool? = nil, wrongCommand: Bool = false,
        browserProfiles: [BrowserProfileInfo]? = nil, chromeProfileMissing: Bool = false,
        carried: Bool = false
    ) -> String {
        var lines = ["\(Product.name) \(host.version) is running."]
        if let path { lines.append("App: \(path)") }
        if let command {
            if let resolved {
                lines.append("computer on PATH: \(command) → \(resolved)")
            } else {
                lines.append("computer on PATH: unavailable")
            }
        }
        for status in permissions {
            let (mark, state) = status.granted ? ("✓", "on") : ("✗", "off")
            let permission = status.permission
            lines.append("\(mark) \(permission.benefit) (macOS \(permission.systemName)): \(state)")
        }
        let screenOff = limited ?? !permissions.contains { $0.permission == .screenRecording && $0.granted }
        if screenOff, permissions.contains(where: { $0.permission == .accessibility && $0.granted }) {
            lines.append("! " + SetupDecision.limitedMessage)
        }
        switch engine.state {
        case .ready:
            let build = [engine.version, engine.commit.map { String($0.prefix(7)) }].compactMap(\.self)
            lines.append("✓ Reading apps and sending input: ready (\(build.joined(separator: ", ")))")
        case .attributedElsewhere:
            lines.append(
                "✗ Reading apps and sending input: macOS counts it as part of another app, so the switches above "
                    + "do not cover it. Quit \(Product.name) and open it from Finder, not from a terminal.")
        case .unavailable:
            lines.append(
                "✗ Reading apps and sending input: did not start. Quit and reopen \(Product.name); "
                    + "if this stays, copy a report from its menu.")
        }
        lines += safetyLines(safety)
        if let browserProfiles { lines += browserLines(browserProfiles) }
        if chromeProfileMissing {
            lines.append(
                "! A recently active Chrome profile lacks Front Desk. Settings → Your browser lists profiles. Only connected profiles appear in computer tabs."
            )
        }
        lines.append("macOS \(macOS) · \(bundleID)")
        lines.append("")
        let actual =
            step
            ?? SetupDecision(
                .init(
                    installed: true,
                    live: Dictionary(uniqueKeysWithValues: permissions.map { ($0.permission, $0.granted) }))
            ).step
        if wrongCommand, actual != .move {
            lines.append(
                "Run “\(path ?? "\(Product.name).app")/Contents/Helpers/computer” instead of the command on PATH.")
            return lines.joined(separator: "\n")
        }
        switch actual {
        case .move: lines.append(InstalledApp.moveInstruction)
        case .permission(.accessibility) where carried:
            lines.append(SystemSettings.instruction(.accessibility))
        case .permission(.accessibility), .repair(.accessibility):
            lines.append("Open \(path ?? Product.name) in Finder to finish Accessibility setup.")
        case .reopen(.accessibility), .restart(.accessibility):
            lines.append("Reopen \(path ?? Product.name) in Finder so macOS can apply Accessibility.")
        default:
            if DoctorReport.isReady(permissions: permissions, engine: engine, safety: safety) {
                if screenOff {
                    lines.append("To turn on screen access, choose Turn On Screen Access in the \(Product.name) menu.")
                } else if command == "", let path {
                    lines.append("Run “\(path)/Contents/Helpers/computer” to use \(Product.name).")
                } else {
                    lines.append("Ready.")
                }
            } else {
                lines.append("Not ready. Tell the user what the lines marked ✗ say.")
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func safetyLines(_ safety: SafetyStatus) -> [String] {
        var lines: [String] = []
        switch safety.stopShortcut {
        case .ready:
            lines.append("✓ Stop shortcut ⌃⌘⎋: ready")
        case .taken:
            lines.append("✗ Stop shortcut ⌃⌘⎋: another app already uses it. Stop is still in \(Product.name)'s menu.")
        }
        let noticing = "Noticing when the user takes over"
        switch safety.activity {
        case .ready:
            let signals = safety.secureInput ? " (mouse events and keyboard activity timing)" : ""
            lines.append("✓ \(noticing): ready\(signals)")
        case .checking:
            lines.append("✗ \(noticing): still checking. Run `computer doctor` again in a few seconds.")
        case .needsSwitch:
            lines.append("✗ \(noticing): needs “\(Permission.accessibility.benefit)” on.")
        case .noKeyPresses:
            lines.append(
                "✗ \(noticing): could not verify key events. \(Product.name) is using activity timing instead. "
                    + "Quit and reopen \(Product.name).")
        }
        if safety.secureInput {
            let owner = safety.secureInputHolder.map { " (macOS reports \($0))" } ?? String()
            lines.append(
                "! Secure input is on\(owner). Keys and text entry are paused. "
                    + "Reading, clicks, and non-text element actions can still run.")
        } else {
            lines.append("✓ Typing: not blocked")
        }
        switch safety.keyboard {
        case .yours:
            lines.append("✓ Keyboard: yours")
        case .elsewhere:
            lines.append(
                "! Keyboard: a panel or another window has focus. Pause keyboard input until focus returns.")
        case .partlyWatched:
            lines.append(
                "! Keyboard: yours, but macOS does not say which window gets key presses, so \(Product.name) checks only "
                    + "the app in front around each input.")
        }
        if let panels = safety.panelFocus {
            lines.append(
                "Background panels held the keyboard. Transfers observed since launch: \(panels.count). "
                    + "Last \(panels.lastMilliseconds) ms, longest \(panels.longestMilliseconds) ms.")
        }
        switch safety.screen {
        case .unlocked:
            lines.append("✓ Screen: unlocked")
        case .locked:
            lines.append("✗ Screen: locked. Agents can't use apps until the user unlocks the Mac.")
        case .otherUser:
            lines.append("✗ Screen: another user is using it. Agents can't use apps until the user switches back.")
        }
        lines.append(
            "✓ Display: stays on while an agent works in an app"
                + (safety.displayAwake ? " (an agent is working now)" : " (no agent is working now)"))
        return lines
    }

    private static func browserLines(_ profiles: [BrowserProfileInfo]) -> [String] {
        guard !profiles.isEmpty else {
            return [
                "! Browser: Chrome extension not connected yet (optional; open \(Product.name) → Settings → Your browser)"
            ]
        }
        return profiles.map { profile in
            return
                "✓ Browser: \(profile.browser) — \(profile.profile) (\(profile.tabCount) tabs, \(profile.uploads.description))"
        }
    }

    /// The live safety checks, as the report shows them.
    static func safety(
        shortcut: StopShortcutState, tap: UserActivityTap, mac: MacState, keyboard: KeyboardState, displayAwake: Bool,
        panelFocus: PanelFocusSummary? = nil
    ) -> SafetyStatus {
        let holder: String?
        let secure: Bool
        switch mac.secureInput {
        case .off: (secure, holder) = (false, nil)
        case .on(let name): (secure, holder) = (true, name)
        }
        return SafetyStatus(
            stopShortcut: shortcut, activity: tap.state(trusted: AXIsProcessTrusted(), secureInput: secure),
            secureInput: secure,
            secureInputHolder: holder, screen: mac.screen, keyboard: keyboard, displayAwake: displayAwake,
            panelFocus: panelFocus)
    }

    private static var macOSVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }
}

extension Permission {
    /// What the switch lets agents do, as the person sees it in Front Desk.
    var benefit: String {
        switch self {
        case .accessibility: "Let agents use your apps"
        case .screenRecording: "Let agents see the apps they work in"
        }
    }

    /// The name System Settings shows.
    var systemName: String {
        switch self {
        case .accessibility: "Accessibility"
        case .screenRecording: "Screen Recording"
        }
    }
}
