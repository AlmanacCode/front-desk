// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Testing
import Wire

struct EngineErrorTests {
    @Test func aChildThatCannotStartIsNotRunning() {
        let problem = EngineError.unavailable(reason: "posix_spawn failed").problem
        #expect(problem.type == .computerNotRunning)
        #expect(problem.effect == .none)
        #expect(problem.exitStatus == 69)
    }

    @Test(arguments: [EngineError.timedOut, .crashed, .deliveryUnconfirmed])
    func aCallCutOffMayHaveRun(_ error: EngineError) {
        let problem = error.problem
        #expect(problem.type == .outcomeUnknown)
        #expect(problem.effect == .unknown)
        #expect(problem.exitStatus == 82)
    }

    @Test func theEngineReasonNeverReachesTheAgent() {
        let problem = EngineError.unavailable(reason: "posix_spawn failed: secret detail").problem
        #expect(!problem.detail.contains("posix_spawn"))
    }
}
