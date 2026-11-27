// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire

/// Where an agent's call meets setup. Before setup, the call puts the first-contact card on the
/// user's screen and waits for the switches, up to its shell's cap; then the agent hears
/// `setup_in_progress` and runs the command again, so its next call simply works. A switch turned
/// off after setup gets the Fix card, once per call. "Not now" answers `setup_declined`, and the
/// card stays away for an hour.
@MainActor
final class SetupGate {
    private let setup: Setup
    private let card: SetupCard
    /// The agent whose request opened setup: the first call past the gate shows it carrying on.
    private var contacted: String?
    /// Set by "Not now" while a call waits, so that call answers at once.
    private var declinedNow = false

    private static let declinedKey = "setupDeclinedAt"

    init(setup: Setup, card: SetupCard) {
        self.setup = setup
        self.card = card
    }

    /// Nil lets the call through; otherwise the Problem it answers with, having run nothing.
    func admit(
        agent: String, session: SessionKey, app: String?, shell: AgentShell, deadline: Deadline
    ) async -> Problem? {
        var missing = Setup.missing()
        if missing.isEmpty { return passed(agent: agent, session: session, app: app) }
        if setup.isFinished { return lost(missing) }
        if let declined = declinedAt, Date().timeIntervalSince(declined) < Timing.setupDeclinedQuiet.timeInterval {
            return Self.declined
        }
        if !setup.isWindowVisible, card.form == nil || isContact {
            card.show(.contact(agent: agent, app: app))
        }
        contacted = agent
        declinedNow = false
        let cap = min(Timing.userWaitCap(for: shell), deadline.remaining - Timing.lineReserve)
        let started = ContinuousClock.now
        while ContinuousClock.now - started < cap {
            do {
                try await Task.sleep(for: Timing.userPoll)
            } catch {
                break
            }
            if declinedNow { return Self.declined }
            missing = Setup.missing()
            if missing.isEmpty { return passed(agent: agent, session: session, app: app) }
        }
        Log.setup.notice("A call waited for setup until its shell's limit")
        return Self.inProgress
    }

    /// "Let's go": the trip, straight away; Hello is skipped, the user knows why they are here.
    func letsGo() {
        card.hide()
        setup.startForAgent()
    }

    /// "Not now", or setup closed before it was done: the waiting call answers `setup_declined`.
    func declined() {
        declinedAt = Date()
        declinedNow = true
        contacted = nil
        if isContact { card.hide() }
    }

    /// `computer setup`: the user said yes to their agent, so setup opens, without taking the keyboard.
    func openSetup() -> String {
        guard !Setup.missing().isEmpty else {
            return "Front Desk is already set up. Run your command again."
        }
        declinedAt = nil
        if isContact { card.hide() }
        setup.openForAgent()
        return "Setup is open on the user's screen. Tell them it's there; when they finish, run your command again."
    }

    private var isContact: Bool {
        if case .contact = card.form { return true }
        return false
    }

    private func passed(agent: String, session: SessionKey, app: String?) -> Problem? {
        if contacted == agent {
            contacted = nil
            card.show(.carryingOn(agent: agent, app: app, session: session))
        } else if isContact {
            card.hide()
        }
        return nil
    }

    /// A switch went off after setup. Without the first, nothing can work; without only the screen
    /// switch, reading and acting still can, and what needs the screen says so itself.
    private func lost(_ missing: [Permission]) -> Problem? {
        if !setup.isWindowVisible, card.form == nil, let first = missing.first {
            card.show(.fix(first))
        }
        guard missing.contains(.accessibility) else { return nil }
        return Problem(
            .permissionMissing,
            detail: "Front Desk can no longer use apps because one of its switches was turned off, so nothing "
                + "ran. A card on the user's screen shows how to turn it back on; ask them to do that, then run "
                + "the command again.")
    }

    private var declinedAt: Date? {
        get { UserDefaults.standard.object(forKey: Self.declinedKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: Self.declinedKey) }
    }

    static var inProgress: Problem {
        Problem(
            .setupInProgress,
            detail: "Setup is open on the user's screen, so nothing ran yet. Tell the user in one line: "
                + "\"A setup card is open on your Mac.\" Then run the same command again, and don't end your turn.")
    }

    static var declined: Problem {
        Problem(
            .setupDeclined,
            detail: "The user chose not to set up Front Desk now, so nothing ran. Ask the user whether they "
                + "want to set up Front Desk; don't run `computer setup` unless they say yes.")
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
        admit: { _, _, _, _, _ in nil }, open: { "Front Desk is already set up. Run your command again." })
}
