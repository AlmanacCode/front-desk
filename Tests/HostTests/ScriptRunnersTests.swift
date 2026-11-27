// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Testing
import Wire

@testable import Host

/// Code mode's limits, with the real runner behind `ScriptRunners` and a fake engine: code that
/// runs away is ended without touching anything else, and the next call says why the variables
/// are gone.
@Suite(.serialized)
struct ScriptRunnersTests {
    let engine = FormEngine()
    let stops = StopSwitch(file: nil, now: .now)
    let files = ScriptHarness.files()

    private func evaluate(
        _ code: String, in runners: ScriptRunners, sessions: Sessions, seconds: Int = 30
    ) async -> RunReply {
        let request = EvaluateRequest(
            session: SessionKey("debug:limits"), shell: .claudeCode, deadline: Deadline(fromNow: .seconds(seconds)),
            code: code)
        return await runners.evaluate(
            code, call: ScriptHarness.call(request, engine: engine, sessions: sessions, files: files))
    }

    @Test func codeThatNeverCallsIsEndedBeforeTheDeadline() async throws {
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        let runners = ScriptRunners(executable: ScriptHarness.runner, stops: stops)
        _ = await evaluate("let kept = 1", in: runners, sessions: sessions)
        let started = ContinuousClock.now
        let reply = await evaluate("while (true) {}", in: runners, sessions: sessions, seconds: 3)
        let took = ContinuousClock.now - started
        #expect(reply.problem?.type == .scriptReset)
        #expect(reply.problem?.detail.hasPrefix("Your code ran for 3 seconds without calling computer") == true)
        #expect(took < .seconds(3))
        #expect(took > .seconds(2))
        #expect(reply.output.hasSuffix("Your JavaScript variables were reset."))
        let next = await evaluate("typeof kept", in: runners, sessions: sessions)
        #expect(next.output == "undefined")
    }

    @Test func codeThatCatchesStopIsEndedASecondLater() async throws {
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        let runners = ScriptRunners(executable: ScriptHarness.runner, stops: stops)
        let code = """
            const contacts = computer.app("Contacts", {emit: false})
            while (true) { try { contacts.state({emit: false}) } catch (e) {} }
            """
        async let reply = evaluate(code, in: runners, sessions: sessions)
        try await Task.sleep(for: .milliseconds(500))
        let pressed = ContinuousClock.now
        stops.stopAll(at: .now)
        let ended = await reply
        #expect(ContinuousClock.now - pressed < .milliseconds(1_800))
        #expect(ended.problem?.type == .userStopped)
        #expect(ended.problem?.exitStatus == 81)
        #expect(ended.output.hasSuffix("Your JavaScript variables were reset."))
    }

    @Test func codeThatObeysStopKeepsItsVariables() async throws {
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        let runners = ScriptRunners(executable: ScriptHarness.runner, stops: stops)
        let code = """
            const contacts = computer.app("Contacts", {emit: false})
            let reads = 0
            while (true) { contacts.state({emit: false}); reads++ }
            """
        async let reply = evaluate(code, in: runners, sessions: sessions)
        try await Task.sleep(for: .milliseconds(300))
        stops.stopAll(at: .now)
        let stopped = await reply
        #expect(stopped.problem?.type == .userStopped)
        #expect(stopped.output.hasSuffix("Your variables are kept."))
        #expect(stopped.output.contains("at line 3"))
    }

    @Test func codeOverOneGigabyteIsEnded() async throws {
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        let runners = ScriptRunners(executable: ScriptHarness.runner, stops: stops)
        let reply = await evaluate(
            "const keep = []\nwhile (true) keep.push(new Float64Array(1 << 24).fill(1))", in: runners,
            sessions: sessions,
            seconds: 60)
        #expect(reply.problem?.type == .scriptReset)
        #expect(reply.problem?.detail.hasPrefix("Your code used more than 1 GB of memory") == true)
        // The failure already said the variables were reset, so the next output does not repeat it.
        #expect(await evaluate("1 + 1", in: runners, sessions: sessions).output == "2")
    }

    @Test func forgettingEndsTheVariablesAndNothingElse() async throws {
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        let runners = ScriptRunners(executable: ScriptHarness.runner, stops: stops)
        _ = await evaluate(
            "const contacts = computer.app(\"Contacts\")\nlet name = \"Priya\"", in: runners, sessions: sessions)
        let request = EvaluateRequest(
            session: SessionKey("debug:limits"), shell: .claudeCode, deadline: Deadline(fromNow: .seconds(5)), code: "")
        let forgot = await runners.forget(
            call: ScriptHarness.call(request, engine: engine, sessions: sessions, files: files))
        #expect(
            try forgot.get().output
                == "Forgot your JavaScript variables. Apps, windows and element IDs stay as they are.")
        let after = await evaluate("name", in: runners, sessions: sessions)
        #expect(after.problem?.type == .scriptError)
        #expect(after.problem?.detail.contains("Can't find variable: name") == true)
        // The element IDs the session was given still work, from a command line or from code.
        let ids = await evaluate(
            "computer.app(\"Contacts\", {emit: false}).set(1, \"Ana\")", in: runners, sessions: sessions)
        #expect(ids.problem == nil)
        #expect(ids.ran == ["set 1 Ana"])
    }

    @Test func aRestartedHostSaysTheVariablesAreGone() async throws {
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        let runners = ScriptRunners(
            executable: ScriptHarness.runner, stops: stops, restarted: [files.folder.lastPathComponent])
        let first = await evaluate("1", in: runners, sessions: sessions)
        #expect(first.output == "Your JavaScript variables were reset because Front Desk restarted.\n\n1")
        #expect(await evaluate("2", in: runners, sessions: sessions).output == "2")
        #expect(
            FileManager.default.fileExists(
                atPath: files.folder.appending(path: ScriptRunners.marker).path(percentEncoded: false)))
    }

    @Test func anIdleSessionLosesItsVariables() async throws {
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        let runners = ScriptRunners(executable: ScriptHarness.runner, stops: stops)
        _ = await evaluate("let kept = 1", in: runners, sessions: sessions)
        await runners.sweep(at: .now + Timing.sessionRecord)
        let next = await evaluate("typeof kept", in: runners, sessions: sessions)
        #expect(
            next.output
                == "Your JavaScript variables were reset because this conversation was idle for 30 minutes.\n\nundefined"
        )
    }

    @Test func aDeadlineBeforeAnActionKeepsTheVariables() async throws {
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        let runners = ScriptRunners(executable: ScriptHarness.runner, stops: stops)
        _ = await evaluate("const contacts = computer.app(\"Contacts\")", in: runners, sessions: sessions)
        let reply = await evaluate(
            "contacts.set(1, \"Ana\")\nconst until = Date.now() + 1500\nwhile (Date.now() < until) {}\ncontacts.set(2, \"Lee\")",
            in: runners, sessions: sessions, seconds: 2)
        #expect(reply.problem?.type == .deadlineReached)
        #expect(
            reply.problem?.detail
                == "This shell allows about 120 seconds per command, so your code stopped before its 2nd action "
                + "(set 2 Lee). The state above is current and your variables are kept; run the rest of your code.")
        #expect(reply.ran == ["set 1 Ana"])
        #expect(reply.output.contains("~\t1 text field (settable) Value: Ana, Placeholder: First"))
        #expect(
            reply.output.hasSuffix("Before it, these actions ran in Contacts:\n  set 1 Ana\nYour variables are kept."))
        #expect(await evaluate("typeof until", in: runners, sessions: sessions).output == "number")
    }
}
