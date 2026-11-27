// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Testing
import Wire

@testable import Host

/// Code mode's golden transcripts, `Tests/Transcripts/js/`: each holds the CLI's requests and, for
/// each, the exchange between the host and the session's real runner, then the host's reply, with a
/// fake engine behind the host. One file per printing rule of `computer js`.
///
/// The `cli` lines are the input. To record a new file, write its `cli` lines and run the tests with
/// `RECORD_TRANSCRIPTS=1` on your Mac; CI only compares.
struct ScriptTranscriptTests {
    static let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Transcripts/js")

    static let files: [String] = {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        return names.filter { $0.hasSuffix(".jsonl") }.sorted()
    }()

    @Test(arguments: files)
    func theExchangeAndTheReplyAreAsRecorded(_ file: String) async throws {
        let (golden, requests) = try Self.load(file)
        let recorded = try await Self.record(requests)
        if ProcessInfo.processInfo.environment["RECORD_TRANSCRIPTS"] == "1" {
            try (recorded.joined(separator: "\n") + "\n").write(
                to: Self.folder.appending(path: file), atomically: true, encoding: .utf8)
            return
        }
        #expect(recorded.map(Self.normalised) == golden.map(Self.normalised))
    }

    /// The host's own loop, with its watch, gives the replies the recording shows.
    @Test(arguments: files)
    func scriptRunnersReplyAsRecorded(_ file: String) async throws {
        let (golden, requests) = try Self.load(file)
        let expected = golden.filter { $0.hasPrefix(#"{"reply":"#) }
        let engine = FormEngine()
        let stops = StopSwitch(file: nil, now: .now)
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        let runners = ScriptRunners(executable: ScriptHarness.runner, stops: stops)
        let files = ScriptHarness.files()
        var replies: [String] = []
        for envelope in requests {
            guard case .evaluate(let request) = envelope.request else { continue }
            let call = ScriptHarness.call(request, engine: engine, sessions: sessions, files: files)
            let reply = await runners.evaluate(request.code, call: call)
            replies.append(try Self.encode(.reply(ReplyEnvelope(id: envelope.id, outcome: .success(reply)))))
        }
        #expect(replies.map(Self.normalised) == expected.map(Self.normalised))
    }

    @Test func onlySelectedAndAllowedAppsAreAcceptedFromTheRunner() async throws {
        let engine = FormEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let request = EvaluateRequest(
            session: nil, shell: .other, deadline: Deadline(fromNow: Timing.engineCall), code: "")
        let call = ScriptHarness.call(request, engine: engine, sessions: sessions, files: ScriptHarness.files())
        var run = try await call.open().get()
        let unknown = ScriptApp(pid: 70, name: "Unselected", bundleId: "example.unselected")
        let beforeSelection = await call.serve(ScriptCall(app: unknown, operation: .windows), &run)
        guard case .failed(let problem) = beforeSelection else {
            Issue.record("The host accepted an app it had never selected")
            return
        }
        #expect(problem.type == .appNotChosen)

        let selected = await call.serve(
            ScriptCall(app: nil, operation: .command(command: .app(name: "Contacts"), emit: false)), &run)
        guard case .done(value: .app(let app), printed: _) = selected else {
            Issue.record("The host failed to select the test app")
            return
        }
        let allowed = await call.serve(ScriptCall(app: app, operation: .windows), &run)
        #expect(allowed == .done(value: .titles(titles: ["New Contact"]), printed: false))

        var updated = ProtectedApps(ownBundleIDs: [])
        updated.add(ProtectedApps.ChosenApp(bundleID: app.bundleId, name: app.name))
        await sessions.protect(updated)
        let afterProtecting = await call.serve(ScriptCall(app: app, operation: .windows), &run)
        guard case .failed(let protectedProblem) = afterProtecting else {
            Issue.record("An existing app object reached an app after the user protected it")
            return
        }
        #expect(protectedProblem.type == .appProtected)
        await call.handBack(&run)
    }

    private static func load(_ file: String) throws -> (lines: [String], requests: [RequestEnvelope]) {
        let text = try String(contentsOf: folder.appending(path: file), encoding: .utf8)
        let lines = text.split(separator: "\n").map(String.init)
        let requests = try lines.compactMap { line -> RequestEnvelope? in
            guard case .cli(let request) = try WireCoding.decode(ScriptTranscriptLine.self, from: Data(line.utf8))
            else { return nil }
            return request
        }
        return (lines, requests)
    }

    /// Plays the host: each request runs through Core's `Call`, as `ScriptRunners` runs it, and every
    /// line of the exchange is kept.
    private static func record(_ requests: [RequestEnvelope]) async throws -> [String] {
        let engine = FormEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let runner = try Runner(executable: ScriptHarness.runner)
        let files = ScriptHarness.files()
        var lines: [ScriptTranscriptLine] = []
        for envelope in requests {
            lines.append(.cli(envelope))
            guard case .evaluate(let request) = envelope.request else { continue }
            let call = ScriptHarness.call(request, engine: engine, sessions: sessions, files: files)
            var run = try await call.open().get()
            let evaluate = ToRunner.evaluate(code: request.code)
            lines.append(.host(evaluate))
            #expect(await runner.send(evaluate))
            var ending = ScriptEnding()
            exchange: while let line = await runner.next() {
                lines.append(.runner(line))
                switch line {
                case .call(let request):
                    let answer = ToRunner.answer(answer: await call.serve(request, &run))
                    lines.append(.host(answer))
                    #expect(await runner.send(answer))
                case .console(let text):
                    call.console(text, &run)
                case .finished(let finished):
                    ending = finished
                    break exchange
                }
            }
            let reply = await call.close(&run, outcome: .finished(ending), note: nil)
            lines.append(.reply(ReplyEnvelope(id: envelope.id, outcome: .success(reply))))
        }
        await runner.end()
        return try lines.map(encode)
    }

    private static func encode(_ line: ScriptTranscriptLine) throws -> String {
        var data = try WireCoding.encodeLine(line)
        data.removeLast()
        return String(decoding: data, as: UTF8.self)
    }

    /// Problem instances are new on every run; everything else must match byte for byte.
    static func normalised(_ line: String) -> String {
        line.replacingOccurrences(
            of: #"urn:uuid:[0-9a-f-]{36}"#, with: "urn:uuid:0", options: .regularExpression)
    }
}

/// What the code-mode tests share: the runner executable this build made, a call built the way
/// the host builds one, and a session folder.
enum ScriptHarness {
    /// `.build/debug/Script`: SwiftPM builds it for these tests, which depend on its target.
    static let runner = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: ".build/debug/Script")

    static let agent = Agent(name: "Claude Code", process: ProcessIdentity(pid: 100, startMicroseconds: 1))

    static func files() -> SessionFiles {
        SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-script-tests-\(UUID())"))
    }

    static func call(
        _ request: EvaluateRequest, engine: any Engine, sessions: Sessions, files: SessionFiles,
        mac: MacAccess = .quiet, clock: CallClock = .continuous
    ) -> Call {
        Call(
            session: request.session ?? SessionKey("debug:script"), agent: agent, shell: request.shell,
            deadline: request.deadline, engine: engine, sessions: sessions, mac: mac,
            instructions: AppInstructions(texts: ["com.apple.AddressBook": "Contacts\n- Fill a field with set."]),
            files: files, clock: clock)
    }
}
