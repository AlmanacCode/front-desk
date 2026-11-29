// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Testing
import Wire

/// The live view hears which window each session works in from the session's calls.
struct WorkingWindowTests {
    private let start = ContinuousClock.Instant.now
    private let claude = Agent(name: "Claude Code", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let mail = App(pid: 501, name: "Mail")
    private let thread = SessionKey("claude:a")

    @Test func aCallThatShowsTheAgentAWindowNamesIt() async throws {
        let sessions = Sessions(stops: StopSwitch(file: nil, now: start), protection: ProtectedApps(ownBundleIDs: []))
        let window = Window(pid: mail.pid, number: 42, title: "Inbox")
        try await sessions.acquire(mail, window: window, for: thread, agent: claude, at: start)
        var state = try await sessions.checkOut(thread, agent: claude, at: start)
        state.current = SessionState.Focus(app: mail, window: window)
        state.lastOutput[mail.pid] = start + .seconds(1)
        await sessions.checkIn(thread, state: state, at: start + .seconds(1))
        // A call that printed nothing new for the app (`apps`, a failed line) names no window.
        let again = try await sessions.checkOut(thread, agent: claude, at: start + .seconds(2))
        await sessions.checkIn(thread, state: again, at: start + .seconds(2))
        _ = try await sessions.end(thread, agent: claude, at: start + .seconds(3))

        var events: [SessionEvent] = []
        for await event in sessions.events.prefix(3) { events.append(event) }
        #expect(events[0] == .working([WorkingSession(session: thread, nameTag: "Claude 1", apps: ["Mail"])]))
        #expect(
            events[1]
                == .workingIn(
                    WorkingWindow(
                        session: thread, agent: "Claude Code", nameTag: "Claude 1", app: mail, window: window)
                ))
        #expect(events[2] == .working([]))
    }

    @Test func aWindowOfAnAppTheSessionNoLongerHoldsIsNotNamed() async throws {
        let sessions = Sessions(stops: StopSwitch(file: nil, now: start), protection: ProtectedApps(ownBundleIDs: []))
        try await sessions.acquire(mail, for: thread, agent: claude, at: start)
        var state = try await sessions.checkOut(thread, agent: claude, at: start)
        _ = try await sessions.end(thread, agent: claude, at: start)
        state.current = SessionState.Focus(app: mail, window: Window(pid: mail.pid, number: 42, title: "Inbox"))
        state.lastOutput[mail.pid] = start + .seconds(1)
        await sessions.checkIn(thread, state: state, at: start + .seconds(1))
        try await sessions.acquire(mail, for: thread, agent: claude, at: start + .seconds(2))

        var events: [SessionEvent] = []
        for await event in sessions.events.prefix(3) { events.append(event) }
        #expect(!events.contains { if case .workingIn = $0 { true } else { false } })
    }
}
