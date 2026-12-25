// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Testing
import Wire

@testable import Host
@testable import computer

/// The CLI's connection against the host's real socket and connection handling, in one process,
/// with a fake engine.
struct SocketTests {
    @Test func helloThenDoctorOverTheRealSocket() async throws {
        let host = try Harness()
        defer { host.remove() }
        let report = try await host.asClient { host in
            try host.connect().call(
                .doctor(DoctorRequest(deadline: SocketTests.deadline)), expecting: DoctorReport.self,
                deadline: SocketTests.deadline
            )
            .get()
        }
        #expect(report.engine == EngineStatus(state: .ready, version: "0.63.2", commit: "ae3caac7e"))
        #expect(report.safety.stopShortcut == .ready)
    }

    @Test func anotherProtocolGetsVersionMismatch() async throws {
        let host = try Harness()
        defer { host.remove() }
        let outcome = try await host.asClient { host in
            let address = try #require(UnixSocketAddress(host.paths.socket))
            guard case .connected(let connection) = HostConnection.open(address) else {
                throw Harness.Unreachable()
            }
            let hello = Hello(
                protocol: ProtocolVersion.current + 1, client: Software(name: "computer", version: "9.0.0"))
            return connection.call(.hello(hello), expecting: HelloReply.self, deadline: SocketTests.deadline)
        }
        guard case .failure(let problem) = outcome else {
            Issue.record("a newer protocol was accepted")
            return
        }
        #expect(problem.type == .versionMismatch)
    }

    @Test func theSocketIsPrivateToThisUser() throws {
        let host = try Harness()
        defer { host.remove() }
        let socket = try FileManager.default.attributesOfItem(atPath: host.paths.socket.path(percentEncoded: false))
        let folder = try FileManager.default.attributesOfItem(
            atPath: host.paths.supportDirectory.path(percentEncoded: false))
        #expect((socket[.posixPermissions] as? Int) == 0o600)
        #expect((folder[.posixPermissions] as? Int) == 0o700)
    }

    @Test func endWithNothingHeldSaysSo() async throws {
        let host = try Harness()
        defer { host.remove() }
        let reply = try await host.asClient { host in
            try host.connect().call(
                .end(EndRequest(session: SessionKey("debug:a"))), expecting: EndReply.self,
                deadline: SocketTests.deadline
            ).get()
        }
        #expect(reply.released.isEmpty)
        #expect(reply.output == "You were not using any app, so nothing changed.")
    }

    /// Stop binds to the calling process too: here the test process itself is the agent, so a new
    /// session key, or none at all, is refused just the same, including over a reused connection.
    @Test func afterStopEveryKeyFromTheSameProcessIsRefused() async throws {
        let host = try Harness()
        defer { host.remove() }
        let outcomes = try await host.asClient { host in
            let connection = try host.connect()
            _ = try connection.call(
                .end(EndRequest(session: SessionKey("debug:a"))), expecting: EndReply.self,
                deadline: SocketTests.deadline
            )
            .get()
            #expect(host.stops.stopAll(at: .now).count == 1)
            return [SessionKey("debug:a"), SessionKey("debug:fresh"), nil].map { session in
                connection.call(
                    .end(EndRequest(session: session)), expecting: EndReply.self, deadline: SocketTests.deadline)
            }
        }
        for outcome in outcomes {
            guard case .failure(let problem) = outcome else {
                Issue.record("a stopped agent's call ran")
                return
            }
            #expect(problem.type == .userStopped)
            #expect(problem.exitStatus == 81)
        }
    }

    @Test func aSilentHostReportsDeadlineReachedNotNotRunning() async throws {
        let dir = URL(filePath: "/tmp/cu-to-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { _ = try? FileManager.default.removeItem(at: dir) }
        let socketURL = dir.appending(path: "silent.sock")
        let address = try #require(UnixSocketAddress(socketURL))
        let listener = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        #expect(listener >= 0)
        defer { Darwin.close(listener) }
        #expect(address.withSockaddr { Darwin.bind(listener, $0, $1) } == 0)
        #expect(Darwin.listen(listener, 1) == 0)

        let outcome: Result<BrowserReply, Problem> = try await withCheckedThrowingContinuation { continuation in
            Thread {
                let peerThread = Thread {
                    let accepted = Darwin.accept(listener, nil, nil)
                    if accepted >= 0 {
                        Thread.sleep(forTimeInterval: 0.5)
                        Darwin.close(accepted)
                    }
                }
                peerThread.start()
                guard case .connected(let connection) = HostConnection.open(address) else {
                    continuation.resume(throwing: Harness.Unreachable())
                    return
                }
                let req = BrowserRequest(
                    session: nil, shell: .antigravity, deadline: Deadline(fromNow: .milliseconds(150)),
                    action: .listTabs(profile: nil))
                let result = connection.call(
                    .browser(req), expecting: BrowserReply.self, deadline: Deadline(fromNow: .milliseconds(150)))
                continuation.resume(returning: result)
            }.start()
        }
        guard case .failure(let problem) = outcome else {
            Issue.record("silent host unexpectedly succeeded")
            return
        }
        #expect(problem.type == .deadlineReached)
        #expect(problem.effect == .none)
    }

    /// The switches are fine: the person has to quit one of the two copies.
    @Test func anotherCopysCommandIsToldWhichCopyRuns() async throws {
        let running = "/Applications/Front Desk.app"
        let host = try Harness(bundle: URL(filePath: running))
        defer { host.remove() }
        let requested = "/Applications/Almanac.app/Contents/Helpers/Almanac Computer Use.app"
        let outcome = try await host.asClient { host in
            let address = try #require(UnixSocketAddress(host.paths.socket))
            guard case .connected(let connection) = HostConnection.open(address) else { throw Harness.Unreachable() }
            let hello = Hello(
                client: Software(name: "computer", version: ProductVersion.current), bundlePath: requested)
            return connection.call(.hello(hello), expecting: HelloReply.self, deadline: Self.deadline)
        }
        guard case .failure(let problem) = outcome else {
            Issue.record("a command of another copy was let in")
            return
        }
        #expect(problem.type == .anotherCopyRunning)
        #expect(problem.exitStatus == 77)
        #expect(problem.detail.contains(running) && problem.detail.contains(requested))
    }

    fileprivate static var deadline: Deadline { Deadline(fromNow: .seconds(5)) }

    /// A host socket in a short temporary home (`sun_path` allows 104 bytes), serving a fake engine.
    fileprivate struct Harness: Sendable {
        let paths: HostPaths
        let stops: StopSwitch

        init(bundle: URL? = nil) throws {
            let home = URL(filePath: "/tmp/cu-\(UUID().uuidString.prefix(8))")
            paths = HostPaths(bundleID: "test.computeruse", home: home)
            _ = try SingleInstance(paths: paths)
            let socket = try HostSocket(paths: paths)
            let engine = FakeEngine(
                answer: .success(EngineHealth(version: "0.63.2", commit: "ae3caac7e", attributedToHost: true)))
            let safety = SafetyStatus(
                stopShortcut: .ready, activity: .ready, secureInput: false, secureInputHolder: nil, screen: .unlocked,
                keyboard: .yours, displayAwake: false)
            let doctor = Doctor(engine: engine, bundleID: paths.bundleID, bundle: bundle, safety: { safety })
            let stops = StopSwitch(file: paths.stopMarks, now: .now)
            let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
            self.stops = stops
            let scripts = ScriptRunners(executable: ScriptHarness.runner, stops: stops)
            socket.acceptForever { client in
                Task {
                    await ClientConnection(
                        client: client, doctor: doctor, sessions: sessions, engine: engine, mac: .quiet,
                        instructions: AppInstructions(texts: [:]), scripts: scripts, setup: .done,
                        caches: home.appending(path: "caches"), callers: VerifiedCallers()
                    ).serve()
                }
            }
        }

        /// Runs `body` as the CLI runs: blocking on a thread of its own. On Swift's cooperative pool
        /// the blocking reads would hold the threads the host's connection tasks need to answer them,
        /// and a runner with few cores would deadlock until the deadline.
        func asClient<Value: Sendable>(_ body: @escaping @Sendable (Harness) throws -> Value) async throws -> Value {
            try await withCheckedThrowingContinuation { continuation in
                Thread { [self] in continuation.resume(with: Result { try body(self) }) }.start()
            }
        }

        /// A connection that has said `hello`.
        func connect() throws -> HostConnection {
            let address = try #require(UnixSocketAddress(paths.socket))
            guard case .connected(let connection) = HostConnection.open(address) else {
                throw Unreachable()
            }
            let hello = Hello(client: Software(name: "computer", version: ProductVersion.current))
            _ = try connection.call(.hello(hello), expecting: HelloReply.self, deadline: SocketTests.deadline).get()
            return connection
        }

        func remove() {
            let home = paths.supportDirectory.deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent()
            _ = try? FileManager.default.removeItem(at: home)
        }

        struct Unreachable: Error {}
    }
}

struct CutOffTests {
    private func request(_ lines: [(String, Command)]) -> RunRequest {
        RunRequest(
            session: nil, shell: .codex, deadline: Deadline(fromNow: .seconds(9)),
            lines: lines.map { BatchLine(text: $0.0, command: $0.1) })
    }

    @Test func onlyACallThatMayHaveActedCountsAsCutOff() {
        let click = ("click 12", Command.click(target: .element(id: ElementID(12)), options: Click()))
        let state = ("state", Command.state(full: false, screenshot: false))
        #expect(ClientConnection.cutOff(request([click]), RunReply(output: "", ran: ["click 12"])) == "click 12")
        #expect(ClientConnection.cutOff(request([state]), RunReply(output: "", ran: ["state"])) == nil)
        let unknown = Problem(.outcomeUnknown, detail: "", effect: .unknown)
        #expect(
            ClientConnection.cutOff(request([click]), RunReply(output: "", ran: [], problem: unknown)) == "click 12")
        let refused = Problem(.userActing, detail: "")
        #expect(ClientConnection.cutOff(request([click]), RunReply(output: "", ran: [], problem: refused)) == nil)
        #expect(
            ClientConnection.cutOff(request([state, click]), RunReply(output: "", ran: ["state", "click 12"]))
                == "a batch of 2 lines")
    }
}

/// `computer js` over the real socket: the request, the session's runner and the reply.
struct ScriptSocketTests {
    @Test func codeRunsAndItsVariablesAreForgotten() async throws {
        let host = try SocketTests.Harness()
        defer { host.remove() }
        let session = SessionKey("debug:socket-js")
        let (value, again, forgot) = try await host.asClient { host in
            let evaluate = { (code: String) in
                try host.connect().call(
                    .evaluate(
                        EvaluateRequest(
                            session: session, shell: .claudeCode, deadline: SocketTests.deadline, code: code)),
                    expecting: RunReply.self, deadline: SocketTests.deadline
                ).get()
            }
            let first = try evaluate("let n = 20; n + 1")
            let second = try evaluate("let n = n * 2; n")
            let forgot = try host.connect().call(
                .forget(ForgetRequest(session: session)), expecting: ForgetReply.self, deadline: SocketTests.deadline
            )
            .get()
            return (first, second, forgot)
        }
        #expect(value.value == .number(21))
        #expect(value.output == "21")
        #expect(again.value == .number(40))
        #expect(forgot.output.hasPrefix("Forgot your JavaScript variables."))
    }
}
