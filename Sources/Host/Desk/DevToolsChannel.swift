// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Darwin
import Foundation
import Wire

/// Chrome and the host share an inherited socket. Chrome expects commands on fd 3 and replies on
/// fd 4, framed with NUL bytes. No listening port grants other local apps access to the browser.
actor DevToolsChannel {
    nonisolated let pid: pid_t
    private let socket: Descriptor
    private var buffer = LineBuffer(delimiter: 0)
    private var nextID = 1
    private var waiting: [Int: CheckedContinuation<JSONValue?, Never>] = [:]
    private var closed = false
    private var reaped = false

    init(executable: URL, arguments: [String]) throws(DeskError) {
        var pair: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { throw .spawn(errno) }
        let parent = Descriptor(pair[0])
        parent.closeOnExec()
        // Neither of Chrome's reserved descriptors may overwrite the source of its other dup.
        let child = fcntl(pair[1], F_DUPFD_CLOEXEC, 5)
        let duplicateError = errno
        Darwin.close(pair[1])
        guard child >= 0 else {
            parent.close()
            throw .spawn(duplicateError)
        }
        defer { Darwin.close(child) }
        var noSignal: Int32 = 1
        setsockopt(parent.rawValue, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))

        var actions: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, child, 3)
        posix_spawn_file_actions_adddup2(&actions, child, 4)

        var attributes: posix_spawnattr_t? = nil
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var defaults = sigset_t()
        sigemptyset(&defaults)
        sigaddset(&defaults, SIGPIPE)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF))

        // Bundle.executableURL can be relative to the bundle's MacOS directory.
        let path = executable.absoluteURL.path(percentEncoded: false)
        let argv = ([path] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        let envp: [UnsafeMutablePointer<CChar>?] = [nil]
        var spawned: pid_t = 0
        let status = posix_spawn(&spawned, path, &actions, &attributes, argv, envp)
        guard status == 0 else {
            parent.close()
            throw .spawn(status)
        }
        pid = spawned
        socket = parent
        let chunks = parent.chunks(threadName: "agent desk browser")
        Task { await self.listen(chunks) }
    }

    /// Sends a command and returns its result, or nil after error, disconnect or timeout.
    func send(_ method: String, _ params: [String: JSONValue] = [:]) async -> JSONValue? {
        guard !closed else { return nil }
        let id = nextID
        nextID += 1
        let message = JSONValue.object([
            "id": .number(Double(id)), "method": .string(method), "params": .object(params),
        ])
        do {
            var data = try JSONEncoder().encode(message)
            data.append(0)
            guard socket.writeAll(data) else { return nil }
        } catch {
            Log.desk.error("The agents' browser did not take a command")
            return nil
        }
        Task {
            try await Task.sleep(for: DeskTiming.browserCommand)
            self.answer(id, with: nil)
        }
        return await withCheckedContinuation { waiting[id] = $0 }
    }

    /// Close the connection and reap the child. The unreaped PID still belongs to this browser.
    func end() async {
        if !closed { socket.shutdown() }
        for signal in [SIGTERM, SIGKILL] {
            let deadline = ContinuousClock.now + DeskTiming.browserQuit
            while !reap() && ContinuousClock.now < deadline {
                do {
                    try await Task.sleep(for: DeskTiming.browserPoll)
                } catch {
                    break
                }
            }
            guard !reap() else { return }
            Darwin.kill(pid, signal)
        }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
        reaped = true
    }

    private func reap() -> Bool {
        if reaped { return true }
        var status: Int32 = 0
        let result = waitpid(pid, &status, WNOHANG)
        reaped = result == pid || (result == -1 && errno == ECHILD)
        return reaped
    }

    private func listen(_ chunks: AsyncStream<Data>) async {
        var readingReplies = true
        for await chunk in chunks {
            guard readingReplies else { continue }
            do {
                for message in try buffer.append(chunk) {
                    let decoded = try JSONDecoder().decode(JSONValue.self, from: message)
                    guard case .number(let id)? = decoded["id"], let command = Int(exactly: id) else { continue }
                    answer(command, with: decoded["error"] == nil ? decoded["result"] ?? .null : nil)
                }
            } catch {
                Log.desk.error("The agents' browser wrote an unreadable reply")
                socket.shutdown()
                // Drain until read() finishes before releasing the descriptor number.
                readingReplies = false
            }
        }
        socket.close()
        closed = true
        for continuation in waiting.values { continuation.resume(returning: nil) }
        waiting = [:]
    }

    private func answer(_ id: Int, with result: JSONValue?) {
        waiting.removeValue(forKey: id)?.resume(returning: result)
    }
}
