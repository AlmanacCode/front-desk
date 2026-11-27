// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Testing

struct RestartBudgetTests {
    private let start = ContinuousClock.Instant.now

    private func budget() -> RestartBudget {
        RestartBudget(delays: [.seconds(1), .seconds(2), .seconds(4)], limit: 5, window: .seconds(300))
    }

    @Test func startsAtOnceWithNoFailures() {
        #expect(budget().decision(at: start) == .startNow)
    }

    @Test func waitsLongerAfterEachFailureInARow() {
        var budget = budget()
        budget.recordFailure(at: start)
        #expect(budget.decision(at: start) == .startAfter(.seconds(1)))
        budget.recordFailure(at: start + .seconds(1))
        #expect(budget.decision(at: start + .seconds(1)) == .startAfter(.seconds(2)))
        budget.recordFailure(at: start + .seconds(3))
        budget.recordFailure(at: start + .seconds(7))
        #expect(budget.decision(at: start + .seconds(8)) == .startAfter(.seconds(3)))
        #expect(budget.decision(at: start + .seconds(11)) == .startNow)
    }

    @Test func stopsAfterTheLimitInsideTheWindow() {
        var budget = budget()
        for second in 0..<5 {
            budget.recordFailure(at: start + .seconds(second * 10))
        }
        #expect(budget.decision(at: start + .seconds(60)) == .exhausted)
    }

    @Test func oldFailuresAgeOut() {
        var budget = budget()
        for second in 0..<5 {
            budget.recordFailure(at: start + .seconds(second))
        }
        #expect(budget.decision(at: start + .seconds(305)) == .startNow)
    }
}
