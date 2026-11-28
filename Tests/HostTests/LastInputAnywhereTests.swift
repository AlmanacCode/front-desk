// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import CoreGraphics
import Testing

@testable import Host

/// The user's last input anywhere, from the activity tap and the window server's counters.
struct LastInputAnywhereTests {
    private let now = ContinuousClock.Instant.now

    private func counter(_ type: CGEventType, _ secondsAgo: Double) -> LastInputAnywhere.Counter {
        LastInputAnywhere.Counter(type: type, secondsAgo: secondsAgo)
    }

    @Test func theLatestOfBothWitnessesCounts() {
        let tap = UserInput(at: now - .seconds(9), typing: false)
        let latest = LastInputAnywhere.latest(
            tap: tap, counters: [counter(.keyDown, 2), counter(.leftMouseDown, 30)], notUser: [:], now: now)
        #expect(latest == UserInput(at: now - .seconds(2), typing: true, appKnown: false))
    }

    @Test func keyPressesTheTapCannotSeeUnderSecureInputStillCount() {
        let latest = LastInputAnywhere.latestHardware(
            [counter(.flagsChanged, 0.5), counter(.keyDown, 30)], now: now)
        #expect(latest == UserInput(at: now - .milliseconds(500), typing: true, appKnown: false))
        let rule = YieldRule(cap: .zero)
        #expect(
            rule.decide(app: "Notes", lastInput: latest, lastOutput: now, waitStarted: now, now: now)
                == .refuse(.userActing(app: "Notes", typing: true, appKnown: false)))
    }

    @Test func aCounterReadingOfOurOwnClickIsNotTheUsers() {
        // Our foreground click 1 s ago, as the tap saw it with our marker; the counter reads the
        // same click a few milliseconds apart.
        let ours = now - .seconds(1)
        let latest = LastInputAnywhere.latest(
            tap: UserInput(at: now - .seconds(20), typing: true), counters: [counter(.leftMouseDown, 1.004)],
            notUser: [CGEventType.leftMouseDown.rawValue: ours], now: now)
        #expect(latest == UserInput(at: now - .seconds(20), typing: true))
        // A click of the user's 0.5 s after ours is theirs.
        let theirs = LastInputAnywhere.latest(
            tap: nil, counters: [counter(.leftMouseDown, 0.5)],
            notUser: [CGEventType.leftMouseDown.rawValue: ours], now: now)
        #expect(theirs.map { now - $0.at } == .milliseconds(500))
    }

    @Test func countersThatSayNeverAreIgnored() {
        let latest = LastInputAnywhere.latest(
            tap: nil,
            counters: [counter(.keyDown, .infinity), counter(.scrollWheel, 1e12), counter(.otherMouseDown, -1)],
            notUser: [:], now: now)
        #expect(latest == nil)
    }
}
