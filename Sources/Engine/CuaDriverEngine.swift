// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Core
import Darwin
import Foundation
public import Wire

/// The host's connection to cua-driver. Owns the child process and its generations, the table of
/// calls in flight and their deadlines. One generation at a time: a new one starts only after the
/// old one is ended, and every call belongs to the generation it was sent on, so a dying child and
/// its replacement never share a call.
public actor CuaDriverEngine: Engine {
    private let launch: EngineLaunch
    private let pidFile: EnginePIDFile
    private var budget = RestartBudget()
    private var generation: Generation?
    private var starting: Task<Generation, any Error>?
    private var lastGenerationNumber = 0
    private var lastRequestID = 0
    private var pending: [Int: PendingCall] = [:]
    /// The window each window's latest screenshot was taken of (a panel process's, for a sandboxed
    /// app's Open and Save panels), so pixel input lands where the agent looked.
    var captures: [String: [Window: PixelCapture]] = [:]
    let windowFrame: @Sendable (Window) -> Rect?
    let panelProcesses: @Sendable (Int32) -> Set<Int32>

    public init(
        launch: EngineLaunch, pidFile: EnginePIDFile, windowFrame: @escaping @Sendable (Window) -> Rect?,
        panelProcesses: @escaping @Sendable (Int32) -> Set<Int32> = { _ in [] }
    ) {
        self.windowFrame = windowFrame
        self.panelProcesses = panelProcesses
        self.launch = launch
        self.pidFile = pidFile
    }

    /// Asks the child for its version and whether macOS attributes it to the host.
    public func health(deadline: Deadline) async throws(EngineError) -> EngineHealth {
        let report = try await callTool("health_report", ["include": .array([.string("binary_version")])], deadline)
        let permissions = try await callTool("check_permissions", ["prompt": .bool(false)], deadline)
        return try Self.health(report: report, permissions: permissions, hostBundleID: launch.hostBundleID)
    }

    /// Maps the results of `health_report` and `check_permissions` (read-only; it never prompts).
    /// Attribution comes from the responsible process macOS names, the identity its permission
    /// checks use, not from the child's own idea of its parent.
    static func health(
        report: JSONValue, permissions: JSONValue, hostBundleID: String
    ) throws(EngineError) -> EngineHealth {
        let build = report["structuredContent"]?["build"]
        guard let version = build?["version"]?.stringValue else {
            throw .unavailable(reason: "health_report has no build.version")
        }
        let responsible = permissions["structuredContent"]?["source"]?["responsible_bundle_id"]?.stringValue
        return EngineHealth(
            version: version,
            commit: build?["git_sha"]?.stringValue,
            attributedToHost: responsible == hostBundleID)
    }

    /// Ends every call in flight, and the generation they run on: a call the child is still running
    /// could post input after the person took the Mac back. Nothing in flight, nothing ends.
    public func cancelInFlight() -> Bool {
        guard let generation, pending.values.contains(where: { $0.generation == generation.number }) else {
            return false
        }
        Log.engine.notice("Ended the calls in flight for the user (generation \(generation.number, privacy: .public))")
        end(generation, failing: .cancelled, countsAsFailure: false)
        return true
    }

    /// Ends the current generation, for a host that is quitting.
    public func shutdown() {
        guard let generation else { return }
        end(generation, failing: .crashed, countsAsFailure: false)
    }

    /// Calls one tool. A refusal (`isError`, or an action result whose effect is `refused`) is
    /// thrown as `.refused`, classified once from the tool's error code.
    func callTool(
        _ name: String, _ arguments: [String: JSONValue], _ deadline: Deadline, mutationPID: Int32? = nil,
        connected: (@Sendable () -> Bool)? = nil, pixelCapture: PixelCapture? = nil
    ) async throws(EngineError) -> JSONValue {
        let started = ContinuousClock.now
        var stages = ""
        defer {
            if Log.timingEnabled {
                let elapsed = Int(((ContinuousClock.now - started).timeInterval * 1000).rounded())
                Log.timing.info(
                    "driver \(name, privacy: .public) \(elapsed, privacy: .public) ms\(stages, privacy: .public)")
            }
        }
        let generation: Generation
        do {
            generation = try await liveGeneration(by: deadline)
        } catch .crashed {
            throw .unavailable(reason: "Child exited before the tool could start")
        }
        let operationDeadline = min(deadline, Deadline(fromNow: Timing.engineCall))
        guard operationDeadline.remaining > .zero else { throw .appUnavailable }
        if let mutationPID, pending.values.contains(where: { $0.mutationPID == mutationPID }) {
            throw .appUnavailable
        }
        let result: JSONValue
        do {
            result = try await request(
                "tools/call", MCP.toolCall(name, arguments: arguments), on: generation, by: operationDeadline,
                mutationPID: mutationPID, connected: connected, pixelCapture: pixelCapture)
        } catch .crashed where mutationPID == nil {
            throw .appUnavailable
        }
        if Log.timingEnabled, let parts = result["_meta"]?["usealmanac.com/front_desk_timing_ms"] {
            stages = Self.timingStages(parts)
        }
        // A posted point click cannot confirm that the receiver handled mouse-down.
        let pointClick = name == "click" && arguments["x"] != nil && arguments["y"] != nil
        if let failure = EngineRefusals.failure(
            in: result, tool: name, pointClick: pointClick, explicitAction: arguments["action"] != nil)
        {
            let structured = result["structuredContent"]
            // The tool's own words say why; they stay in this Mac's log, for whoever debugs it.
            let reason = result["content"]?.arrayValue?.first?["text"]?.stringValue.map { String($0.prefix(300)) }
            let code = EngineRefusals.code(structured) ?? structured?["effect"]?.stringValue ?? "no code"
            Log.engine.notice(
                "\(name, privacy: .public) failed: \(code, privacy: .public) \(reason ?? "(no reason given)", privacy: .private)"
            )
            if mutationPID != nil, case .refused(.other(let code)) = failure,
                ["none", "tool_invocation_failed", "tool_output_invalid"].contains(code)
            {
                throw .deliveryUnconfirmed
            }
            if case .refused(let refusal) = failure, let pid = arguments["pid"]?.numberValue.map({ Int32($0) }) {
                throw .refused(EngineRefusals.forProcess(refusal, running: Self.isRunning(pid)))
            }
            throw failure
        }
        return result
    }

    /// Whether a process with this pid exists. A pid macOS has handed to a new process since is a
    /// rare false yes, and leaves the refusal as the child gave it.
    static func isRunning(_ pid: Int32) -> Bool {
        pid > 0 && (kill(pid, 0) == 0 || errno == EPERM)
    }

    private static func timingStages(_ parts: JSONValue) -> String {
        ["dispatch", "ax_walk", "cursor_glide", "input_delivery", "post_action_wait"]
            .compactMap { name in
                parts[name]?.numberValue.map { "; \(name) \(Int($0)) ms" }
            }
            .joined()
    }

    /// Each app request expires independently. An expired mutation keeps its PID reserved until
    /// its reply arrives: the native operation may still be in progress and must not be replayed.
    private func request(
        _ method: String, _ params: JSONValue, on generation: Generation, by deadline: Deadline,
        mutationPID: Int32? = nil, connected: (@Sendable () -> Bool)? = nil, pixelCapture: PixelCapture? = nil
    ) async throws(EngineError) -> JSONValue {
        lastRequestID += 1
        let id = lastRequestID
        let line: Data
        do {
            line = try WireCoding.encodeLine(MCPRequest(id: id, method: method, params: params))
        } catch {
            throw .unavailable(reason: "cannot encode \(method): \(error)")
        }
        do {
            return try await withCheckedThrowingContinuation { continuation in
                // Panel resolution and a cold handshake can suspend after the host checked the caller.
                if let connected, !connected() {
                    continuation.resume(throwing: EngineError.refused(.callerLeft))
                    return
                }
                if let pixelCapture, !pixelCapture.stillFits(windowFrame(pixelCapture.window)) {
                    continuation.resume(throwing: EngineError.refused(.screenshotNeeded))
                    return
                }
                pending[id] = PendingCall(
                    generation: generation.number,
                    mutationPID: mutationPID,
                    continuation: continuation,
                    timer: Task { [weak self] in
                        do {
                            try await Task.sleep(for: deadline.remaining)
                        } catch {
                            return
                        }
                        await self?.expire(id)
                    })
                do throws(EngineError) {
                    try generation.process.send(line)
                } catch {
                    finish(id, with: .failure(error))
                }
            }
        } catch let error as EngineError {
            throw error
        } catch {
            throw .unavailable(reason: "unexpected \(error)")
        }
    }

    private func notify(_ method: String, on generation: Generation) throws(EngineError) {
        do {
            try generation.process.send(WireCoding.encodeLine(MCPRequest(id: nil, method: method, params: nil)))
        } catch let error as EngineError {
            throw error
        } catch {
            throw .unavailable(reason: "cannot encode \(method): \(error)")
        }
    }

    private func finish(_ id: Int, with outcome: Result<JSONValue, EngineError>) {
        guard let call = pending.removeValue(forKey: id) else { return }
        call.timer.cancel()
        call.continuation?.resume(with: outcome.mapError { $0 })
    }

    private func expire(_ id: Int) {
        guard let call = pending[id], let continuation = call.continuation else { return }
        Log.engine.error("An engine call passed its deadline in generation \(call.generation, privacy: .public)")
        if call.mutationPID != nil {
            pending[id]?.continuation = nil
            continuation.resume(throwing: EngineError.timedOut)
        } else {
            finish(id, with: .failure(.appUnavailable))
        }
    }

    /// The generation to send on, starting one if none runs. Callers that arrive while one is
    /// starting wait for that start rather than sending before its handshake.
    private func liveGeneration(by deadline: Deadline) async throws(EngineError) -> Generation {
        if let generation, starting == nil { return generation }
        let start =
            starting
            ?? Task { [launch] in
                try await self.startGeneration(launch, by: deadline)
            }
        starting = start
        defer { starting = nil }
        do {
            return try await start.value
        } catch let error as EngineError {
            throw error
        } catch {
            throw .unavailable(reason: "unexpected \(error)")
        }
    }

    private func startGeneration(_ launch: EngineLaunch, by deadline: Deadline) async throws(EngineError) -> Generation
    {
        switch budget.decision(at: .now) {
        case .startNow:
            break
        case .startAfter(let delay):
            guard delay < deadline.remaining else {
                throw .unavailable(reason: "restarting after a failure")
            }
            do {
                try await Task.sleep(for: delay)
            } catch {
                throw .unavailable(reason: "cancelled while waiting to restart")
            }
        case .exhausted:
            throw .unavailable(reason: "failed too often; not restarting yet")
        }

        lastGenerationNumber += 1
        let startDeadline = min(deadline, Deadline(fromNow: Timing.engineStart))
        let daemon: EngineProcess
        let process: EngineProcess
        do throws(EngineError) {
            try Self.removeStaleSocket(launch.socket)
            daemon = try EngineProcess(launch, role: .daemon)
            do throws(EngineError) {
                try await Self.waitForSocket(launch.socket, by: startDeadline)
                process = try EngineProcess(launch, role: .proxy)
            } catch {
                daemon.terminate()
                throw error
            }
        } catch {
            budget.recordFailure(at: .now)
            throw error
        }
        let generation = Generation(number: lastGenerationNumber, process: process, daemon: daemon)
        self.generation = generation
        pidFile.record([daemon.pid, process.pid])
        Task { await self.read(generation) }
        Log.engine.info(
            "Started engine generation \(generation.number, privacy: .public): \(daemon.pid, privacy: .public), \(process.pid, privacy: .public)"
        )

        do {
            _ = try await request(
                "initialize", MCP.initialize(clientVersion: ProductVersion.current), on: generation, by: startDeadline)
            try notify("notifications/initialized", on: generation)
        } catch {
            end(generation, failing: error, countsAsFailure: true)
            throw error
        }
        return generation
    }

    /// Reads the child's replies until its stdout closes, then fails whatever it left unanswered.
    private func read(_ generation: Generation) async {
        var lines = LineBuffer()
        for await chunk in generation.process.output {
            do {
                for line in try lines.append(chunk) {
                    deliver(line)
                }
            } catch {
                Log.engine.error("The engine sent a line over \(error.limit, privacy: .public) bytes")
                break
            }
        }
        if self.generation?.number == generation.number {
            Log.engine.error("Engine generation \(generation.number, privacy: .public) closed its output")
            end(generation, failing: .crashed, countsAsFailure: true)
        }
    }

    private func deliver(_ line: Data) {
        let reply: MCPReply
        do {
            reply = try WireCoding.decode(MCPReply.self, from: line)
        } catch {
            Log.engine.debug("Ignoring an engine line that is not a reply")
            return
        }
        guard let id = reply.id else { return }
        if let failure = reply.error {
            Log.engine.error("Engine error \(failure.code, privacy: .public): \(failure.message, privacy: .private)")
            finish(id, with: .failure(pending[id]?.mutationPID == nil ? .appUnavailable : .deliveryUnconfirmed))
        } else {
            finish(id, with: .success(reply.result?.value ?? .null))
        }
    }

    private func end(_ generation: Generation, failing error: EngineError, countsAsFailure: Bool) {
        guard self.generation?.number == generation.number else { return }
        captures.removeAll()
        self.generation = nil
        generation.process.terminate()
        generation.daemon.terminate()
        pidFile.removeRecord()
        if countsAsFailure { budget.recordFailure(at: .now) }
        for (id, call) in pending where call.generation == generation.number {
            finish(id, with: .failure(error))
        }
    }

    struct Generation: Sendable {
        let number: Int
        /// The proxy the host speaks MCP to.
        let process: EngineProcess
        /// The process that runs the tools and draws the agent cursor.
        let daemon: EngineProcess
    }

    /// A socket left by an earlier daemon would make the new one's start look done before it is.
    private static func removeStaleSocket(_ socket: URL) throws(EngineError) {
        guard FileManager.default.fileExists(atPath: socket.path(percentEncoded: false)) else { return }
        do {
            try FileManager.default.removeItem(at: socket)
        } catch {
            throw .unavailable(reason: "cannot remove the old daemon socket: \(error)")
        }
    }

    /// The daemon creates its socket once it can take connections; until then, the proxy would fail.
    private static func waitForSocket(_ socket: URL, by deadline: Deadline) async throws(EngineError) {
        guard let address = UnixSocketAddress(socket) else { throw .unavailable(reason: "socket path too long") }
        while true {
            let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            let connected = address.withSockaddr { connect(descriptor, $0, $1) } == 0
            close(descriptor)
            if connected { return }
            guard deadline.remaining > Timing.engineSocketPoll else {
                throw .unavailable(reason: "daemon socket not ready")
            }
            do {
                try await Task.sleep(for: Timing.engineSocketPoll)
            } catch {
                throw .unavailable(reason: "cancelled while the daemon started")
            }
        }
    }

    private struct PendingCall {
        let generation: Int
        let mutationPID: Int32?
        var continuation: CheckedContinuation<JSONValue, any Error>?
        let timer: Task<Void, Never>
    }
}
