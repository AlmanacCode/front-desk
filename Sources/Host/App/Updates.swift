// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import Sparkle

/// Signed updates. Sparkle checks the appcast once a day, downloads a new version in the
/// background and checks its EdDSA signature and code signature. The new version is installed only
/// while no agent holds an app: installing restarts the host, and an action cut off by a restart
/// can only answer `outcome_unknown`. Nothing about the Mac is sent with the check
/// (`SUEnableSystemProfiling` is off).
///
/// Builds without an `SUFeedURL` (development builds) never check.
@MainActor
final class Updates: NSObject {
    private var updater: SPUUpdater?
    /// Installs the downloaded update and restarts the host. Held until no agent is working.
    private var pending: (() -> Void)?
    private var idle = true
    /// Set just before Sparkle restarts the host into the new version.
    private static let restartKey = "restartedByUpdate"

    /// Whether this launch is the restart after an update, which must stay as quiet as a start by
    /// an agent: no setup or Settings window in front of the user's work. Answers once.
    static func restartedByUpdate(_ defaults: UserDefaults = .standard) -> Bool {
        guard defaults.bool(forKey: restartKey) else { return false }
        defaults.removeObject(forKey: restartKey)
        return true
    }

    /// Starts Sparkle when this build has an appcast; nil when it has none.
    static func start(bundle: Bundle = .main) -> Updates? {
        guard bundle.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return nil }
        let updates = Updates()
        let driver = SPUStandardUserDriver(hostBundle: bundle, delegate: updates)
        let updater = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: driver, delegate: updates)
        do {
            try updater.start()
        } catch {
            Log.ui.error("Updates could not start: \(error, privacy: .public)")
            return nil
        }
        updates.updater = updater
        return updates
    }

    /// "Check for Updates…" for Settings: a check the user asked for, with Sparkle's own window.
    var canCheck: Bool { updater?.canCheckForUpdates ?? false }

    func checkNow() {
        NSApplication.shared.activate()
        updater?.checkForUpdates()
    }

    /// Called on every sweep with whether any agent holds an app. A waiting update installs on
    /// the first sweep with none.
    func agentsWorking(_ working: Bool) {
        idle = !working
        guard idle, let install = pending else { return }
        pending = nil
        Log.ui.notice("Installing the downloaded update: no agent is working")
        install()
    }

    /// Installs now when no agent is working, else on the first sweep with none.
    func hold(_ install: @escaping () -> Void) {
        if idle {
            install()
        } else {
            Log.ui.notice("An update is ready; it installs once no agent is working")
            pending = install
        }
    }
}

extension Updates: SPUUpdaterDelegate {
    /// A background download finished. Sparkle would wait for the user to quit, which a menu bar
    /// app rarely sees, so the host installs it itself once agents are idle.
    func updater(
        _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        hold(immediateInstallHandler)
        return true
    }

    /// The user chose "Install and Relaunch": the restart still waits for working agents.
    func updater(
        _ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
        untilInvokingBlock installHandler: @escaping () -> Void
    ) -> Bool {
        guard !idle else { return false }
        hold(installHandler)
        return true
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        UserDefaults.standard.set(true, forKey: Self.restartKey)
    }
}

extension Updates: SPUStandardUserDriverDelegate {
    /// A menu bar app must not put a window in front of the user's work for an update nobody asked
    /// about; Sparkle then never shows a scheduled update's window.
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        false
    }
}
