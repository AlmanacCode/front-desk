// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Testing
import Wire

struct ProblemTests {
    @Test func exitStatusFollowsTheCategory() {
        #expect(Problem(.invalidCommand, detail: "").exitStatus == 64)
        #expect(Problem(.computerNotRunning, detail: "").exitStatus == 69)
        #expect(Problem(.sandboxBlocked, detail: "").exitStatus == 77)
        #expect(Problem(.outcomeUnknown, detail: "", effect: .unknown).exitStatus == 82)
    }

    /// The ask loop's contract: run it again, the person said no, or nobody answered.
    @Test func theAskLoopsTypesKeepTheirStatuses() {
        #expect(Problem(.waitingForPerson, detail: "").exitStatus == 75)
        #expect(Problem(.declinedByPerson, detail: "").exitStatus == 77)
        #expect(Problem(.askExpired, detail: "").exitStatus == 69)
    }

    @Test func userStoppedIsTheOneExceptionToItsCategory() {
        let problem = Problem(.userStopped, detail: "")
        #expect(problem.category == .needsAuth)
        #expect(problem.exitStatus == 81)
    }

    @Test func anInternalErrorSaysWhetherAnythingMayHaveRun() {
        #expect(Problem(.internalError, detail: "").exitStatus == 82)
        #expect(Problem(.internalError, detail: "", category: .unavailable).exitStatus == 69)
    }

    @Test(arguments: ProblemType.allCases)
    func typesFollowTheNounStateNaming(_ type: ProblemType) {
        let parts = type.rawValue.split(separator: "_")
        #expect(parts.count >= 2)
        #expect(type.rawValue == type.rawValue.lowercased())
    }
}
