// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Darwin
import Foundation
import Testing

@testable import Engine

/// An app that quit or crashed is reported as gone, not as an app with no window open. Live on
/// macOS 14.6, a fixture killed mid-session made every later read refuse `window_not_found`, and
/// the agent was told to open a window with File > New in a process that no longer existed.
struct AppExitTests {
    @Test func aRefusalAboutAnExitedProcessIsTheAppQuitting() {
        for refusal: EngineError.Refusal in [
            .windowGone, .elementGone, .elementCovered, .notReachable, .needsForeground, .notShown, .notSettable,
            .menuUnavailable, .textNotFound, .textAmbiguous(count: 2),
        ] {
            #expect(EngineRefusals.forProcess(refusal, running: false) == .appGone)
            #expect(EngineRefusals.forProcess(refusal, running: true) == refusal)
        }
    }

    @Test func aStopALockOrASwitchSaysMoreThanTheExitAndAnUnknownCodeStaysUnknown() {
        for refusal: EngineError.Refusal in [
            .sessionEnded, .screenLocked, .permissionMissing, .screenAccessOff, .appNotFound, .other(code: "x"),
        ] {
            #expect(EngineRefusals.forProcess(refusal, running: false) == refusal)
        }
    }

    @Test func aProcessThatExitedIsNotRunning() throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/true")
        try process.run()
        process.waitUntilExit()
        #expect(!CuaDriverEngine.isRunning(process.processIdentifier))
        #expect(CuaDriverEngine.isRunning(getpid()))
        #expect(!CuaDriverEngine.isRunning(0))
    }
}
