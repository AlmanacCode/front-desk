// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Darwin
import Foundation
import Wire

/// One desk display, held by its own process, `Contents/Helpers/agent-desk`. macOS keeps a display
/// whose origin was moved until the process that made it exits, so letting the desk go means
/// ending that process. The holder's standard input and output are one socket: the host closing
/// its end, or the host crashing, ends the holder and its display with it.
actor DeskHolder {
    nonisolated let slot: Int
    nonisolated let pid: pid_t
    private let socket: Descriptor
    private var buffer = LineBuffer()
    private var report: DeskReport?
    private var wasReady = false
    private var waiting: [CheckedContinuation<DeskReport?, Never>] = []
    private var ended = false
    private let onEnd: @Sendable (DeskHolder, DeskRelease) -> Void

    init(slot: Int, executable: URL, onEnd: @escaping @Sendable (DeskHolder, DeskRelease) -> Void) throws(DeskError) {
        var pair: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { throw .spawn(errno) }
        let host = Descriptor(pair[0])
        host.closeOnExec()
        var on: Int32 = 1
        setsockopt(pair[0], SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

        var actions: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, pair[1], STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, pair[1], STDOUT_FILENO)
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        var attributes: posix_spawnattr_t? = nil
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var defaults = sigset_t()
        sigemptyset(&defaults)
        sigaddset(&defaults, SIGPIPE)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF))

        let path = executable.path(percentEncoded: false)
        var spawned: pid_t = 0
        let argv: [UnsafeMutablePointer<CChar>?] = [strdup(path), strdup(String(slot)), nil]
        let envp: [UnsafeMutablePointer<CChar>?] = [nil]
        let status = posix_spawn(&spawned, path, &actions, &attributes, argv, envp)
        argv.forEach { free($0) }
        close(pair[1])
        guard status == 0 else {
            host.close()
            throw .spawn(status)
        }
        self.slot = slot
        self.onEnd = onEnd
        pid = spawned
        socket = host
        let chunks = host.chunks(threadName: "agent desk \(slot)")
        Task { await self.read(chunks) }
    }

    /// The holder's first word: the display parked, or why it gave up. Nil when it said nothing in
    /// time.
    func ready(within limit: Duration) async -> DeskReport? {
        if report == nil, !ended {
            let pid = pid
            Task {
                try await Task.sleep(for: limit)
                self.timedOut(pid)
            }
            _ = await withCheckedContinuation { waiting.append($0) }
        }
        return report
    }

    /// Lets the display go: the holder exits when its input closes, and is ended if it does not.
    /// Only the host's writing side closes, so the holder can still say why it goes.
    func release() {
        guard !ended else { return }
        _ = Darwin.shutdown(socket.rawValue, SHUT_WR)
        let pid = pid
        Task {
            try await Task.sleep(for: DeskTiming.holderExit)
            self.endIfRunning(pid)
        }
    }

    private func read(_ chunks: AsyncStream<Data>) async {
        for await chunk in chunks {
            let lines: [Data]
            do {
                lines = try buffer.append(chunk)
            } catch {
                break
            }
            for line in lines {
                do {
                    let decoded = try JSONDecoder().decode(DeskReport.self, from: line)
                    take(decoded)
                } catch {
                    Log.desk.error("A desk display's holder wrote a line it should not")
                }
            }
        }
        socket.close()
        ended = true
        var status: Int32 = 0
        waitpid(pid, &status, 0)
        // A display that was up has gone with its holder: the desk learns why once.
        if wasReady {
            if case .releasing(let reason) = report { onEnd(self, reason) } else { onEnd(self, .asked) }
        }
        resume()
    }

    private func take(_ decoded: DeskReport) {
        switch decoded {
        case .ready(_, let frame, let scale, let milliseconds):
            Log.desk.notice(
                """
                Desk display \(self.slot, privacy: .public) up in \(milliseconds, privacy: .public) ms at \
                \(frame.x, privacy: .public),\(frame.y, privacy: .public) \
                \(frame.width, privacy: .public)×\(frame.height, privacy: .public) @\(scale, privacy: .public)x
                """)
            report = decoded
            wasReady = true
        case .releasing(let reason):
            Log.desk.notice(
                "Desk display \(self.slot, privacy: .public) going: \(reason.rawValue, privacy: .public)")
            report = decoded
        }
        resume()
    }

    private func resume() {
        let continuations = waiting
        waiting = []
        for continuation in continuations { continuation.resume(returning: report) }
    }

    private func timedOut(_ pid: pid_t) {
        guard report == nil else { return }
        Log.desk.error("A desk display did not come up in time")
        release()
        resume()
    }

    private func endIfRunning(_ pid: pid_t) {
        guard !ended else { return }
        kill(pid, SIGKILL)
    }
}

enum DeskError: Error, Equatable {
    case spawn(Int32)
}
