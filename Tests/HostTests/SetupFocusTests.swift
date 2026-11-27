// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Testing

@testable import Host

/// Setup takes the keyboard for the user's own click, and for its own steps only once the user
/// has paused: a relaunch while they type never catches their keys.
struct SetupFocusTests {
    private let now = ContinuousClock.Instant.now

    private func typed(_ secondsAgo: Double) -> UserInput {
        UserInput(at: now - .milliseconds(Int(secondsAgo * 1_000)), typing: true)
    }

    @Test func theUsersOwnClickTakesTheKeyboardEvenWhileTheyType() {
        #expect(SetupFocus.userClick.takesKeyboard(lastInput: typed(0.1), now: now))
    }

    @Test func aStepSetupStartedNeverTakesTheKeyboard() {
        #expect(!SetupFocus.setupStep.takesKeyboard(lastInput: typed(0.2), now: now))
        #expect(!SetupFocus.setupStep.takesKeyboard(lastInput: typed(4.9), now: now))
        #expect(!SetupFocus.setupStep.takesKeyboard(lastInput: typed(5), now: now))
        #expect(!SetupFocus.setupStep.takesKeyboard(lastInput: nil, now: now))
    }

    /// The relaunch for the screen switch was the case that held the keyboard for 20 s while the
    /// user typed: it is setup's step, not the user's click. A plain open is the user's.
    @Test func onlyAnOpenByTheUserCountsAsTheirClick() {
        #expect(SetupLaunch.current(arguments: ["Front Desk", SetupLaunch.resumeArgument]).focus == .setupStep)
        #expect(SetupLaunch.agent.focus == .setupStep)
        #expect(SetupLaunch.login.focus == .setupStep)
        #expect(SetupLaunch.user.focus == .userClick)
    }
}
