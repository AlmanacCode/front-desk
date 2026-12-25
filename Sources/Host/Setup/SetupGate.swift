// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire

/// Where an agent's call meets setup. Before setup, the call puts the first-contact card on the
/// user's screen and waits for the switches, up to its shell's cap; then the agent hears
/// `setup_in_progress` and runs the command again, so its next call simply works. A switch turned
/// off after setup gets the Fix card, once per call. "Not now" answers `setup_declined`, and the
/// card stays away for an hour. A carried copy shows no card: a call it cannot run hears at once which
/// switch is off.
@MainActor
final class SetupGate {
    private let setup: Setup
    private let card: SetupCard
    /// The agent whose request opened setup: the first call past the gate shows it carrying on.
    private var contacted: String?
    /// Set by "Not now" while a call waits, so that call answers at once.
    private var declinedNow = false
    private var accepted = false

    private static let declinedKey = "setupDeclinedAt"

    init(setup: Setup, card: SetupCard) {
        self.setup = setup
        self.card = card
    }

    /// Nil lets the call through; otherwise the Problem it answers with, having run nothing.
    func admit(
        agent: String, session: SessionKey, app: String?, shell: AgentShell, deadline: Deadline
    ) async -> Problem? {
        let decision = setup.decision
        if decision.allowsApps { return passed(agent: agent, session: session, app: app) }
        if decision.step == .move {
            return .wrongLocation(setup.bundle)
        }
        if setup.isCarried {
            return Problem(
                .permissionMissing,
                detail: "\(Product.name) needs Accessibility, so nothing ran. "
                    + SystemSettings.instruction(.accessibility))
        }
        if setup.isFinished { return lost() }
        if let declined = declinedAt, Date().timeIntervalSince(declined) < Timing.setupDeclinedQuiet.timeInterval {
            return Self.declined
        }
        if card.form == nil || isContact, MacStatus.current().screen == .unlocked {
            card.show(.contact(agent: agent, app: app))
        }
        contacted = agent
        declinedNow = false
        guard accepted else { return inProgress }
        let cap = min(Timing.userWaitCap(for: shell), deadline.remaining - Timing.lineReserve)
        let started = ContinuousClock.now
        while ContinuousClock.now - started < cap {
            do {
                try await Task.sleep(for: Timing.userPoll)
            } catch {
                break
            }
            if declinedNow { return Self.declined }
            if setup.decision.allowsApps { return passed(agent: agent, session: session, app: app) }
        }
        Log.setup.notice("A call waited for setup until its shell's limit")
        return inProgress
    }

    /// "Let's go": the trip, straight away; Hello is skipped, the user knows why they are here.
    func letsGo() {
        accepted = true
        card.hide()
        setup.startForAgent()
    }

    /// "Not now", or setup closed before it was done: the waiting call answers `setup_declined`.
    func declined() {
        declinedAt = Date()
        declinedNow = true
        accepted = false
        contacted = nil
        if isContact { card.hide() }
    }

    /// The CLI offers a passive invitation. Only a click inside the card opens setup.
    func openSetup() -> String {
        if setup.decision.step == .move { return InstalledApp.moveInstruction }
        if setup.isCarried, case .permission(let permission) = setup.decision.step {
            return SystemSettings.instruction(permission)
        }
        if setup.decision.step == .finish && !setup.isUnfinished {
            return "\(Product.name) is already set up. Run your command again."
        }
        declinedAt = nil
        if card.form == nil || isContact, MacStatus.current().screen == .unlocked {
            card.show(.contact(agent: contacted ?? "An agent", app: nil))
        }
        return "Open \(setup.appPath) in Finder to finish setup."
    }

    private var isContact: Bool {
        if case .contact = card.form { return true }
        return false
    }

    private func passed(agent: String, session: SessionKey, app: String?) -> Problem? {
        if contacted == agent {
            contacted = nil
            accepted = false
            card.show(.carryingOn(agent: agent, app: app, session: session))
        } else if isContact {
            card.hide()
        }
        return nil
    }

    private func lost() -> Problem {
        if card.form == nil { card.show(.fix(.accessibility)) }
        return Problem(
            .permissionMissing,
            detail: "\(Product.name) needs Accessibility. Open \(setup.appPath) in Finder to restore it.")
    }

    private var declinedAt: Date? {
        get { UserDefaults.standard.object(forKey: Self.declinedKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: Self.declinedKey) }
    }

    var inProgress: Problem {
        Problem(
            .setupInProgress,
            detail: "Nothing ran. Open \(setup.appPath) in Finder to finish setup, then retry.")
    }

    static var declined: Problem {
        Problem(
            .setupDeclined,
            detail: "The user chose not to set up \(Product.name) now, so nothing ran. Ask the user whether they "
                + "want to set up \(Product.name); don't run `computer setup` unless they say yes.")
    }
}

/// What a connection may ask of setup, as plain functions: the gate in the app, an always-open
/// door in tests that run without the switches.
struct SetupAccess: Sendable {
    var admit:
        @Sendable (_ agent: String, _ session: SessionKey, _ app: String?, _ shell: AgentShell, _ deadline: Deadline)
            async -> Problem?
    var open: @Sendable () async -> String

    @MainActor
    static func gate(_ gate: SetupGate) -> SetupAccess {
        SetupAccess(
            admit: { agent, session, app, shell, deadline in
                await gate.admit(agent: agent, session: session, app: app, shell: shell, deadline: deadline)
            },
            open: { await gate.openSetup() })
    }

    /// Setup is done and every switch is on.
    static let done = SetupAccess(
        admit: { _, _, _, _, _ in nil }, open: { "\(Product.name) is already set up. Run your command again." })
}
