// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Testing
import Wire
import os

@testable import Host

/// Inside code, the user still comes first, and the guard counts from the agent's last output: the
/// end of its previous call. A state printed inside the call does not count, because the model
/// sees nothing until the call returns.
struct ScriptYieldTests {
    /// The time the calls read, moved by the test.
    final class Clock: Sendable {
        let start = ContinuousClock.Instant.now
        private let offset = OSAllocatedUnfairLock(initialState: Duration.zero)
        /// The user's latest key press in Contacts.
        private let input = OSAllocatedUnfairLock<UserInput?>(initialState: nil)

        var now: ContinuousClock.Instant { start + offset.withLock { $0 } }
        var call: CallClock { CallClock(now: { [self] in now }, sleep: { [self] in advance($0) }) }
        func advance(_ duration: Duration) { offset.withLock { $0 += duration } }
        func userTypes() { input.withLock { $0 = UserInput(at: now, typing: true) } }
        func lastInput(_ pid: Int32) -> UserInput? { pid == 9 ? input.withLock { $0 } : nil }
    }

    /// The person typed a first name after the previous call. Code that printed the state and then
    /// writes both names keeps their first name, and still writes the last one.
    @Test func theUsersTypingSinceThePreviousCallKeepsTheirFieldAndLetsTheRestRun() async throws {
        let clock = Clock()
        var mac = MacAccess.quiet
        mac.lastUserInput = { clock.lastInput($0) }
        let stops = StopSwitch(file: nil, now: .now)
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        let runners = ScriptRunners(executable: ScriptHarness.runner, stops: stops)
        let engine = FormEngine()
        let files = ScriptHarness.files()
        func evaluate(_ code: String) async -> RunReply {
            let request = EvaluateRequest(
                session: SessionKey("debug:yield"), shell: .codex, deadline: Deadline(fromNow: .seconds(9)), code: code)
            return await runners.evaluate(
                code,
                call: ScriptHarness.call(
                    request, engine: engine, sessions: sessions, files: files, mac: mac, clock: clock.call))
        }
        _ = await evaluate("const contacts = computer.app(\"Contacts\")")
        clock.advance(.seconds(1))
        clock.userTypes()
        await engine.personTyped("Bea", in: "first")
        clock.advance(.seconds(9))
        let reply = await evaluate(
            """
            if (contacts.waitFor("Bea").length !== 1) throw Error("Missed the changed field")
            if (contacts.waitFor("missing-control").length) throw Error("Unexpected match")
            contacts.state()
            const types = []
            for (const [id, name] of [[1, "Ana"], [2, "Lee"]]) {
              try { contacts.set(id, name) } catch (e) { types.push(e.type) }
            }
            types
            """)
        #expect(reply.value == .array([.string("app_changed")]))
        #expect(reply.ran == ["set 2 Lee"])
        #expect(await engine.values["first"] == "Bea")
        #expect(await engine.values["last"] == "Lee")
        // The call's output showed the field as it is now, so the next call may write it.
        let next = await evaluate("contacts.set(1, \"Ana\")")
        #expect(next.problem == nil)
        #expect(next.ran == ["set 1 Ana"])
    }
}
