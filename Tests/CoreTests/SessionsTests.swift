// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Testing
import Wire

@testable import Core

struct SessionsTests {
    private let start = ContinuousClock.Instant.now
    private let claude = Agent(name: "Claude Code", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let codex = Agent(name: "Codex", process: ProcessIdentity(pid: 200, startMicroseconds: 2))
    private let mail = App(pid: 501, name: "Mail")
    private let notes = App(pid: 502, name: "Notes")
    private let claudeThread = SessionKey("claude:a")
    private let codexThread = SessionKey("codex:b")

    @Test func cursorNamesAreNumberedPerAgentAndStayWithTheSession() async throws {
        let sessions = Sessions(stops: StopSwitch(file: nil, now: start), protection: ProtectedApps(ownBundleIDs: []))
        let anotherCodexThread = SessionKey("codex:another")
        for (thread, agent, name) in [
            (codexThread, codex, "Codex 1"),
            (claudeThread, claude, "Claude 1"),
            (anotherCodexThread, codex, "Codex 2"),
        ] {
            let state = try await sessions.checkOut(thread, agent: agent, at: start)
            #expect(state.engineSession?.nameTag == name)
            await sessions.checkIn(thread, state: state, at: start)
        }

        try await sessions.acquire(mail, for: codexThread, agent: codex, at: start)
        _ = try await sessions.end(codexThread, agent: codex, at: start)
        let resumed = try await sessions.checkOut(codexThread, agent: codex, at: start)
        #expect(resumed.engineSession?.nameTag == "Codex 1")
        await sessions.checkIn(codexThread, state: resumed, at: start)
    }

    @Test func aResumedSessionKeepsTheNameStillInRecently() async throws {
        let sessions = Sessions(stops: StopSwitch(file: nil, now: start), protection: ProtectedApps(ownBundleIDs: []))
        try await sessions.acquire(mail, for: codexThread, agent: codex, at: start)
        await sessions.note(.stoppedByUser, app: mail.name, session: codexThread)
        let resumes = start + Timing.sessionRecord
        await sessions.sweep(at: resumes)

        let second = SessionKey("codex:second")
        try await sessions.acquire(notes, for: second, agent: codex, at: resumes)
        try await sessions.acquire(mail, for: codexThread, agent: codex, at: resumes)
        let active = await sessions.working
        #expect(active.first { $0.session == second }?.nameTag == "Codex 2")
        #expect(active.first { $0.session == codexThread }?.nameTag == "Codex 1")

        let expires = resumes + Timing.recentlyKept
        await sessions.sweep(at: expires)
        try await sessions.acquire(mail, for: SessionKey("codex:third"), agent: codex, at: expires)
        #expect(await sessions.working.first?.nameTag == "Codex 1")
    }

    @Test func anExitedClientReleasesItsWindowBeforeTheNextSweep() async throws {
        let exited = claude.process
        let sessions = Sessions(
            stops: StopSwitch(file: nil, now: start), protection: ProtectedApps(ownBundleIDs: []),
            alive: { $0 != exited })
        let window = Window(pid: notes.pid, number: 1, title: "Dispatch")
        let peer = Window(pid: notes.pid, number: 2, title: "Archive")
        let helper = Agent(name: "Claude Code", process: ProcessIdentity(pid: 100, startMicroseconds: 3))
        try await sessions.acquire(notes, window: window, for: claudeThread, agent: claude, at: start)
        try await sessions.acquire(notes, window: peer, for: claudeThread, agent: helper, at: start)
        try await sessions.acquire(notes, window: window, for: codexThread, agent: codex, at: start)
        await #expect(throws: SessionError.windowInUse(app: "Notes", holder: "Claude 1", window: peer.title)) {
            try await sessions.acquire(notes, window: peer, for: codexThread, agent: codex, at: start)
        }
        #expect(await sessions.working.count == 2)
    }

    @Test func aCallOutlivingItsClientStillOwnsTheWindow() async throws {
        let sessions = Sessions(
            stops: StopSwitch(file: nil, now: start), protection: ProtectedApps(ownBundleIDs: []),
            alive: { _ in false })
        let state = try await sessions.checkOut(claudeThread, agent: claude, at: start)
        try await sessions.acquire(notes, for: claudeThread, agent: claude, at: start)
        await #expect(throws: SessionError.windowInUse(app: "Notes", holder: "Claude 1")) {
            try await sessions.acquire(notes, for: codexThread, agent: codex, at: start)
        }
        await sessions.checkIn(claudeThread, state: state, at: start)
        try await sessions.acquire(notes, for: codexThread, agent: codex, at: start)
        #expect(await sessions.working.map(\.session) == [codexThread])
    }

    @Test func anAppWithoutAWindowHasOneOwner() async throws {
        let sessions = Sessions(stops: StopSwitch(file: nil, now: start), protection: ProtectedApps(ownBundleIDs: []))
        try await sessions.acquire(mail, for: claudeThread, agent: claude, at: start)
        await #expect(throws: SessionError.windowInUse(app: "Mail", holder: "Claude 1")) {
            try await sessions.acquire(mail, for: codexThread, agent: codex, at: start + .seconds(1))
        }
        try await sessions.acquire(notes, for: codexThread, agent: codex, at: start + .seconds(1))
        #expect(
            await sessions.working == [
                WorkingSession(session: claudeThread, nameTag: "Claude 1", apps: ["Mail"]),
                WorkingSession(session: codexThread, nameTag: "Codex 1", apps: ["Notes"]),
            ])
    }

    @Test func sessionsHoldSiblingWindowsIndependently() async throws {
        let sessions = Sessions(stops: StopSwitch(file: nil, now: start), protection: ProtectedApps(ownBundleIDs: []))
        let inbox = Window(pid: mail.pid, number: 42, title: "Inbox")
        let compose = Window(pid: mail.pid, number: 43, title: "Compose")
        try await sessions.acquire(mail, window: inbox, for: claudeThread, agent: claude, at: start)
        try await sessions.acquire(
            mail, window: inbox, observing: true, for: codexThread, agent: codex, at: start)
        try await sessions.acquire(mail, window: compose, for: codexThread, agent: codex, at: start)
        let renamed = Window(pid: mail.pid, number: 42, title: "Archive")
        await #expect(throws: SessionError.windowInUse(app: "Mail", holder: "Claude 1", window: "Archive")) {
            try await sessions.acquire(mail, window: renamed, for: codexThread, agent: codex, at: start)
        }
        let focus = SessionState.Focus(app: mail, window: compose)
        let deadline = Deadline(fromNow: .seconds(5))
        await #expect(throws: SessionError.windowInUse(app: "Mail", holder: "Claude 1")) {
            _ = try await sessions.beginInput(
                focus, input: .menu(["File", "New"]), session: codexThread, agent: codex, deadline: deadline,
                clock: .continuous)
        }
        _ = try await sessions.end(claudeThread, agent: claude, at: start)
        _ = try await sessions.beginInput(
            focus, input: .menu(["File", "New"]), session: codexThread, agent: codex, deadline: deadline,
            clock: .continuous)
        await #expect(throws: SessionError.windowInUse(app: "Mail", holder: "Codex 1", window: "Archive")) {
            try await sessions.acquire(mail, window: renamed, for: claudeThread, agent: claude, at: start)
        }
        await sessions.finishInput(
            focus, input: .menu(["File", "New"]), session: codexThread, changedAt: nil)
        try await sessions.acquire(mail, window: renamed, for: codexThread, agent: codex, at: start)
        await #expect(throws: SessionError.windowInUse(app: "Mail", holder: "Codex 1", window: "Compose")) {
            try await sessions.acquire(mail, window: compose, for: claudeThread, agent: claude, at: start)
        }
    }

    @Test func takingAnAppTwiceKeepsOneLease() async throws {
        let sessions = Sessions(stops: StopSwitch(file: nil, now: start), protection: ProtectedApps(ownBundleIDs: []))
        try await sessions.acquire(mail, for: claudeThread, agent: claude, at: start)
        try await sessions.acquire(mail, for: claudeThread, agent: claude, at: start + .seconds(1))
        #expect(await sessions.working.first?.apps == ["Mail"])
    }

    @Test func endReleasesTheSessionsAppsForOthers() async throws {
        let sessions = Sessions(stops: StopSwitch(file: nil, now: start), protection: ProtectedApps(ownBundleIDs: []))
        try await sessions.acquire(mail, for: claudeThread, agent: claude, at: start)
        try await sessions.acquire(notes, for: claudeThread, agent: claude, at: start)
        #expect(try await sessions.end(claudeThread, agent: claude, at: start + .seconds(1)) == [mail, notes])
        #expect(try await sessions.end(claudeThread, agent: claude, at: start + .seconds(2)).isEmpty)
        try await sessions.acquire(mail, for: codexThread, agent: codex, at: start + .seconds(3))
    }

    @Test func aSessionQuietForAMinuteLetsGoOfItsApps() async throws {
        let sessions = Sessions(stops: StopSwitch(file: nil, now: start), protection: ProtectedApps(ownBundleIDs: []))
        try await sessions.acquire(mail, for: claudeThread, agent: claude, at: start)
        await sessions.sweep(at: start + .seconds(59))
        #expect(await sessions.working.count == 1)
        await sessions.sweep(at: start + .seconds(60))
        #expect(await sessions.working.isEmpty)
        try await sessions.acquire(mail, for: codexThread, agent: codex, at: start + .seconds(61))
    }

    @Test func aCallKeepsTheAppsHeld() async throws {
        let sessions = Sessions(stops: StopSwitch(file: nil, now: start), protection: ProtectedApps(ownBundleIDs: []))
        try await sessions.acquire(mail, for: claudeThread, agent: claude, at: start)
        try await sessions.acquire(mail, for: claudeThread, agent: claude, at: start + .seconds(50))
        await sessions.sweep(at: start + .seconds(100))
        #expect(await sessions.working.count == 1)
    }

    @Test func aStoppedAgentIsRefusedEverywhereAndLetsGoAtOnce() async throws {
        let stops = StopSwitch(file: nil, now: start)
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        try await sessions.acquire(mail, for: claudeThread, agent: claude, at: start)
        let mark = stops.stop(claudeThread, at: start + .seconds(1))
        await sessions.stopped([mark], at: start + .seconds(1))
        #expect(await sessions.working.isEmpty)
        await #expect(throws: SessionError.stopped) {
            try await sessions.end(claudeThread, agent: claude, at: start + .seconds(2))
        }
        await #expect(throws: SessionError.stopped) {
            try await sessions.acquire(mail, for: SessionKey("claude:fresh"), agent: claude, at: start + .seconds(3))
        }
        try await sessions.acquire(mail, for: codexThread, agent: codex, at: start + .seconds(3))
    }

    @Test func stopReleasesEverySessionOfTheStoppedAgentProcess() async throws {
        let stops = StopSwitch(file: nil, now: start)
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        let other = SessionKey("claude:second")
        try await sessions.acquire(mail, for: claudeThread, agent: claude, at: start)
        try await sessions.acquire(notes, for: other, agent: claude, at: start)
        await sessions.stopped([stops.stop(claudeThread, at: start)], at: start)
        #expect(await sessions.working.isEmpty)
    }

    @Test func aStopIsListedInRecentlyAndTheMenuHearsTheRelease() async throws {
        let stops = StopSwitch(file: nil, now: start)
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        try await sessions.acquire(mail, for: claudeThread, agent: claude, at: start)
        await sessions.stopped(stops.stopAll(at: start + .seconds(1)), at: start + .seconds(1))
        var events: [SessionEvent] = []
        for await event in sessions.events.prefix(4) {
            events.append(event)
        }
        #expect(events[0] == .working([WorkingSession(session: claudeThread, nameTag: "Claude 1", apps: ["Mail"])]))
        #expect(events[1] == .working([]))
        guard case .released(let ended) = events[2], case .happened(let entry) = events[3] else {
            Issue.record("no release, or no Recently entry")
            return
        }
        #expect(ended.nameTag == "Claude 1")
        #expect(entry.nameTag == "Claude 1" && entry.app == "Mail" && entry.step == .stoppedByUser)
    }

    @Test func theSweepLiftsAStopOnceTheAgentWentQuiet() async throws {
        let stops = StopSwitch(file: nil, now: start)
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        _ = try await sessions.end(claudeThread, agent: claude, at: start)
        stops.stopAll(at: start)
        await sessions.sweep(at: start + .seconds(15))
        #expect(try await sessions.end(claudeThread, agent: claude, at: start + .seconds(16)).isEmpty)
    }

    @Test func withNoKeyFromTheShellTheAgentProcessIsTheSession() {
        #expect(claude.session(claimed: nil) == SessionKey("process:100.1"))
        #expect(claude.session(claimed: claudeThread) == claudeThread)
    }
}
