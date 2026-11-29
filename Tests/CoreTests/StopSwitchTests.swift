// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Testing
import Wire

struct StopSwitchTests {
    private let start = ContinuousClock.Instant.now
    private let claude = Agent(name: "Claude Code", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let codex = Agent(name: "Codex", process: ProcessIdentity(pid: 200, startMicroseconds: 2))
    private let thread = SessionKey("t3:thread-a")

    @Test func anAgentNeverStoppedIsAdmitted() {
        let stops = StopSwitch(file: nil, now: start)
        #expect(stops.admit(thread, agent: claude, at: start))
    }

    @Test func stoppingASessionRefusesItsNextCall() {
        let stops = StopSwitch(file: nil, now: start)
        #expect(stops.admit(thread, agent: claude, at: start))
        stops.stop(thread, at: start + .seconds(1))
        #expect(!stops.admit(thread, agent: claude, at: start + .seconds(2)))
    }

    @Test func aNewSessionKeyFromTheSameAgentProcessIsStillStopped() {
        let stops = StopSwitch(file: nil, now: start)
        #expect(stops.admit(thread, agent: claude, at: start))
        stops.stop(thread, at: start + .seconds(1))
        #expect(!stops.admit(SessionKey("t3:fresh"), agent: claude, at: start + .seconds(2)))
        #expect(!stops.admit(SessionKey("process:\(claude.process)"), agent: claude, at: start + .seconds(3)))
    }

    @Test func anotherAgentIsNotStoppedByOneAgentsStop() {
        let stops = StopSwitch(file: nil, now: start)
        #expect(stops.admit(thread, agent: claude, at: start))
        #expect(stops.admit(SessionKey("codex:b"), agent: codex, at: start))
        stops.stop(thread, at: start + .seconds(1))
        #expect(stops.admit(SessionKey("codex:b"), agent: codex, at: start + .seconds(2)))
    }

    @Test func stopAllStopsEverySessionSeen() {
        let stops = StopSwitch(file: nil, now: start)
        #expect(stops.admit(thread, agent: claude, at: start))
        #expect(stops.admit(SessionKey("codex:b"), agent: codex, at: start))
        #expect(stops.stopAll(at: start + .seconds(1)).count == 2)
        #expect(!stops.admit(thread, agent: claude, at: start + .seconds(2)))
        #expect(!stops.admit(SessionKey("codex:b"), agent: codex, at: start + .seconds(2)))
    }

    @Test func stopAllAlsoPausesNewCallersAndSurvivesARestart() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "StopAllTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "stops.json")

        let before = StopSwitch(file: file, now: start)
        #expect(before.stopAll(at: start).isEmpty)
        let after = StopSwitch(file: file, now: start)
        #expect(!after.admit(thread, agent: claude, at: start + .seconds(5)))
        after.clearExpired(at: start + .seconds(14))
        #expect(!after.admit(SessionKey("new"), agent: codex, at: start + .seconds(14)))
        after.clearExpired(at: start + .seconds(15))
        #expect(after.admit(SessionKey("new"), agent: codex, at: start + .seconds(15)))
    }

    /// A new agent that starts after the Stop window is not stopped by other agents' calls: a Stop all
    /// pressed at 03:45 refused a fresh agent's first command five minutes later while others called.
    @Test func otherCallersNeverExtendStopAll() {
        let stops = StopSwitch(file: nil, now: start)
        #expect(stops.admit(thread, agent: claude, at: start))
        stops.stopAll(at: start)
        for second in stride(from: 2, through: 300, by: 2) {
            // The stopped agent keeps retrying: it stays stopped, and its retries never reach others.
            #expect(!stops.admit(thread, agent: claude, at: start + .seconds(second)))
            stops.clearExpired(at: start + .seconds(second))
        }
        let fresh = SessionKey("codex:fresh")
        #expect(stops.admit(fresh, agent: codex, at: start + .seconds(300)))
    }

    @Test func aStopClearsAfterFifteenQuietSeconds() {
        let stops = StopSwitch(file: nil, now: start)
        #expect(stops.admit(thread, agent: claude, at: start))
        stops.stop(thread, at: start)
        #expect(stops.clearExpired(at: start + .milliseconds(14_999)).isEmpty)
        #expect(stops.clearExpired(at: start + .seconds(15)).count == 1)
        #expect(stops.admit(thread, agent: claude, at: start + .seconds(16)))
    }

    @Test func anAgentThatKeepsCallingStaysStopped() {
        let stops = StopSwitch(file: nil, now: start)
        #expect(stops.admit(thread, agent: claude, at: start))
        stops.stop(thread, at: start)
        for second in stride(from: 10, through: 60, by: 10) {
            #expect(!stops.admit(SessionKey("t3:new-\(second)"), agent: claude, at: start + .seconds(second)))
            #expect(stops.clearExpired(at: start + .seconds(second)).isEmpty)
        }
        #expect(stops.clearExpired(at: start + .seconds(75)).count == 1)
    }

    @Test func aStopSurvivesARestartOfTheHost() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "StopSwitchTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { _ = try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "stops.json")

        let before = StopSwitch(file: file, now: start)
        #expect(before.admit(thread, agent: claude, at: start))
        before.stop(thread, at: start)

        // A new host, an hour later: the Stop still holds by session and by process, and lasts at
        // least the clearing time from the restart.
        let restart = start + .seconds(3_600)
        let after = StopSwitch(file: file, now: restart)
        #expect(!after.admit(thread, agent: claude, at: restart + .seconds(1)))
        #expect(!after.admit(SessionKey("t3:other"), agent: claude, at: restart + .seconds(2)))
        #expect(after.clearExpired(at: restart + .seconds(10)).isEmpty)
        #expect(after.clearExpired(at: restart + .seconds(17)).count == 1)
        #expect(StopSwitch(file: file, now: restart).marks.isEmpty)
    }

    @Test func aStoppedSessionNeverSeenBindsByKeyAlone() {
        let stops = StopSwitch(file: nil, now: start)
        let mark = stops.stop(thread, at: start)
        #expect(mark.agent == nil)
        #expect(!stops.admit(thread, agent: codex, at: start + .seconds(1)))
        #expect(stops.admit(SessionKey("codex:b"), agent: codex, at: start + .seconds(1)))
    }
}
