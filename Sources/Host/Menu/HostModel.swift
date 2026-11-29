// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Observation
import Wire

/// What the menu shows: a projection of `Sessions`' events, the switches and the kept-out apps,
/// written by nothing else. The menu never keeps its own idea of who is working.
@MainActor
@Observable
final class HostModel {
    private(set) var working: [WorkingSession] = []
    /// The asks waiting for the person or in their hands, oldest first.
    private(set) var asks: [Ask] = []
    /// One row per session per app, the newest first.
    private(set) var recent: [RecentRow] = []
    private(set) var switchesOff: [Permission] = []
    /// The apps agents are kept out of, as the user chose them.
    private(set) var protection: ProtectedApps
    /// The saved choices could not be read, so the defaults apply; the menu says so.
    private(set) var protectionUnreadable = false
    /// A card under the menu bar item is waiting for the user.
    private(set) var cardWaiting = false
    /// Front Desk could not give the person's keyboard back to their app: they must click their
    /// own window. Cleared once a reading shows it back.
    private(set) var keyboardElsewhere = false
    /// Called after every change, for the menu bar glyph.
    @ObservationIgnored var onChange: () -> Void = {}

    init(protection: ProtectedApps = ProtectedApps(ownBundleIDs: [])) {
        self.protection = protection
    }

    /// What one agent did in one app, for Recently.
    struct RecentRow: Equatable {
        let session: SessionKey
        let nameTag: String
        let app: String?
        /// Oldest first, at most `Limits.recentSteps`.
        var steps: [RecentStep]
        var actions: Int
        var latest: Date
    }

    enum Glyph: Equatable {
        case idle
        case working
        /// A switch is off: no agent can work until the user turns it back on.
        case needsYou
    }

    var glyph: Glyph {
        if !switchesOff.isEmpty || cardWaiting || keyboardElsewhere || !asks.isEmpty { return .needsYou }
        return working.isEmpty ? .idle : .working
    }

    func apply(_ event: SessionEvent, now: Date = Date()) {
        switch event {
        case .working(let sessions):
            guard working != sessions else { return }
            working = sessions
        case .happened(let entry):
            record(entry)
            recent = Array(
                recent.prefix(Limits.recentlyEntries)
                    .filter { now.timeIntervalSince($0.latest) < Timing.recentlyKept.timeInterval })
            return
        case .asks(let all):
            let open = all.filter(\.isOpen)
            guard open != asks else { return }
            asks = open
        case .released, .workingIn, .yieldedToPerson:
            return
        }
        onChange()
    }

    /// Adds a step to its session's row for the app, which moves to the top.
    private func record(_ entry: RecentEntry) {
        var row =
            recent.first {
                $0.session == entry.session && $0.app == entry.app && $0.nameTag == entry.nameTag
                    && entry.at.timeIntervalSince($0.latest) < Timing.recentlyKept.timeInterval
            }
            ?? RecentRow(
                session: entry.session, nameTag: entry.nameTag, app: entry.app, steps: [], actions: 0, latest: entry.at)
        recent.removeAll { $0.session == entry.session && $0.app == entry.app }
        row.steps = Array((row.steps + [entry.step]).suffix(Limits.recentSteps))
        row.actions += entry.step.isAction ? 1 : 0
        row.latest = entry.at
        recent.insert(row, at: 0)
    }

    func update(_ permissions: [PermissionStatus]) {
        let off = permissions.filter { !$0.granted }.map(\.permission)
        guard off != switchesOff else { return }
        switchesOff = off
        onChange()
    }

    func keyboard(elsewhere: Bool) {
        guard elsewhere != keyboardElsewhere else { return }
        keyboardElsewhere = elsewhere
        onChange()
    }

    func cardWaiting(_ waiting: Bool) {
        guard waiting != cardWaiting else { return }
        cardWaiting = waiting
        onChange()
    }

    func update(_ protection: ProtectedApps, unreadable: Bool = false) {
        self.protection = protection
        protectionUnreadable = unreadable
        onChange()
    }
}
