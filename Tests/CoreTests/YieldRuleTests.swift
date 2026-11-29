// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Testing
import Wire

struct YieldRuleTests {
    private let start = ContinuousClock.Instant.now
    private let codex = YieldRule(cap: Timing.userWaitCap(for: .codex))
    private let claudeCode = YieldRule(cap: Timing.userWaitCap(for: .claudeCode))

    private func decide(
        _ rule: YieldRule, input: Duration?, typing: Bool = true, output: Duration? = nil,
        waitStarted: Duration = .zero,
        now: Duration
    ) -> YieldRule.Decision {
        rule.decide(
            app: "Slack",
            lastInput: input.map { UserInput(at: start + $0, typing: typing) },
            lastOutput: output.map { start + $0 },
            waitStarted: start + waitStarted,
            now: start + now)
    }

    @Test func noInputActsAtOnce() {
        #expect(decide(codex, input: nil, now: .seconds(1)) == .act)
    }

    @Test func waitsUntilTheUserHasBeenQuietForFiveSeconds() {
        #expect(decide(codex, input: .seconds(1), now: .seconds(2)) == .waitUntil(start + .seconds(6)))
        #expect(decide(codex, input: .seconds(1), output: .zero, now: .milliseconds(5_999)) != .act)
    }

    @Test func actsOnceQuietIfTheUserTouchedNothingSinceTheLastOutput() {
        #expect(decide(codex, input: .seconds(1), output: .seconds(2), now: .seconds(6)) == .act)
    }

    @Test func inputSinceTheLastOutputMeansLookBeforeActing() {
        #expect(
            decide(codex, input: .seconds(3), output: .seconds(1), now: .seconds(9))
                == .look(UserInput(at: start + .seconds(3), typing: true)))
    }

    @Test func inputTheLookAlreadySawLetsTheActionRun() {
        let rule = codex.decide(
            app: "Slack", lastInput: UserInput(at: start + .seconds(3), typing: true), lastOutput: start + .seconds(1),
            looked: start + .seconds(8), waitStarted: start + .seconds(9), now: start + .seconds(9))
        #expect(rule == .act)
    }

    /// The person came back after this call had looked: its plan for the app may be spoilt.
    @Test func inputAfterTheLookRefuses() {
        let rule = codex.decide(
            app: "Slack", lastInput: UserInput(at: start + .seconds(3), typing: false), lastOutput: start + .seconds(1),
            looked: start + .seconds(2), waitStarted: start + .seconds(9), now: start + .seconds(9))
        #expect(rule == .refuse(.appChanged(app: "Slack", why: .byPerson)))
    }

    @Test func codexGivesUpAfterEightSecondsOfTyping() {
        #expect(decide(codex, input: .seconds(7), now: .seconds(7)) == .waitUntil(start + .seconds(8)))
        #expect(
            decide(codex, input: .seconds(8), now: .seconds(8)) == .refuse(.userActing(app: "Slack", typing: true)))
    }

    @Test func claudeCodeWaitsUpToOneHundredSeconds() {
        #expect(decide(claudeCode, input: .seconds(99), now: .seconds(99)) == .waitUntil(start + .seconds(100)))
        #expect(
            decide(claudeCode, input: .seconds(100), typing: false, now: .seconds(100))
                == .refuse(.userActing(app: "Slack", typing: false)))
    }

    @Test func otherShellsGetTheShortCap() {
        #expect(Timing.userWaitCap(for: .other) == Timing.userWaitCap(for: .codex))
        #expect(Timing.userWaitCap(for: .codex) < .seconds(10))
    }
}
