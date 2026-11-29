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

    @Test(arguments: [
        "immediate", "delay", "user input", "new window", "another request", "protected app", "modal sibling",
        "sign-in hold",
    ])
    func confirmedActionReadsAgainOnlyWhenItsReplyCanBeStale(_ scenario: String) async throws {
        let clock = Clock()
        let visible = OSAllocatedUnfairLock(initialState: Set([90]))
        var mac = MacAccess.quiet
        let modal = OSAllocatedUnfairLock<Int?>(initialState: nil)
        mac.modalWindow = { _ in modal.withLock { $0 } }
        mac.onScreenWindows = { _ in visible.withLock { $0 } }
        mac.lastUserInput = { clock.lastInput($0) }
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let engine = FormEngine(confirmSaveByReading: true)
        let request = EvaluateRequest(
            session: nil, shell: .other, deadline: Deadline(fromNow: Timing.engineCall), code: "")
        let call = ScriptHarness.call(
            request, engine: engine, sessions: sessions, files: ScriptHarness.files(), mac: mac, clock: clock.call)
        var run = try await call.open().get()
        let selected = await call.serve(
            .init(app: nil, operation: .command(command: .app(name: "Contacts"), emit: true)), &run)
        guard case .done(value: .app(let app), _) = selected,
            case .done(value: .elements(let buttons), _) = await call.serve(
                .init(app: app, operation: .find(words: "Done")), &run),
            let button = buttons.first
        else {
            Issue.record("Missing test button")
            return
        }
        let answer = await call.serve(
            .init(
                app: app,
                operation: .command(
                    command: .click(target: .element(id: ElementID(button.id)), options: Click()), emit: true)),
            &run)
        #expect(answer == .done(value: .none, printed: false))
        switch scenario {
        case "protected app":
            var protected = ProtectedApps(ownBundleIDs: [])
            protected.add(ProtectedApps.ChosenApp(bundleID: app.bundleId, name: app.name))
            await sessions.protect(protected)
        case "sign-in hold":
            let ask = await sessions.openAsk(
                SessionKey("debug:script"), reason: .signIn, app: engine.contacts, window: engine.window, at: clock.now)
            await sessions.personsTurn(ask.id, at: clock.now)
        case "modal sibling": modal.withLock { $0 = 91 }
        case "delay": clock.advance(.seconds(1))
        case "user input": clock.userTypes()
        case "new window": visible.withLock { _ = $0.insert(91) }
        case "another request": _ = await call.serve(.init(app: app, operation: .windows), &run)
        default: break
        }
        let reads = await engine.reads
        let reply = await call.close(&run, outcome: .finished(ScriptEnding()), note: nil)
        if scenario == "protected app" || scenario == "sign-in hold" {
            #expect(reply.problem?.type == (scenario == "protected app" ? .appProtected : .waitingForPerson))
            #expect(!reply.output.contains("Saved"))
            #expect(await engine.reads == reads)
            return
        }
        #expect(reply.output.contains("Saved"))
        #expect(await engine.reads == reads + (scenario == "immediate" ? 0 : 1))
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
