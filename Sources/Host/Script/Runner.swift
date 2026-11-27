// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Darwin
import Foundation
import Wire

/// One session's code-mode runner: a child process holding that session's JavaScript, and the
/// socket to it. Spawned with `POSIX_SPAWN_CLOEXEC_DEFAULT`, so it inherits nothing of the host's
/// but its end of the socket as fd 3, and an empty environment. It holds no permission and asks
/// the host for everything, so ending it at any moment costs only its variables.
actor Runner {
    nonisolated let pid: pid_t
    private let socket: Descriptor
    private var buffer = LineBuffer()
    /// Lines read and not yet taken, and whether the runner's side has closed.
    private var pending: [Data] = []
    private var closed = false
    private var waiting: CheckedContinuation<Void, Never>?
    /// Since when the runner has been running code without calling the host; nil while it waits
    /// for code or for an answer.
    private var runningSince: ContinuousClock.Instant?
    /// After reaping, the pid may belong to another process: never signal it again.
    private var reaped = false

    init(executable: URL) throws(RunnerError) {
        var pair: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { throw .spawn(errno) }
        let host = Descriptor(pair[0])
        host.closeOnExec()
        var on: Int32 = 1
        setsockopt(pair[0], SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

        var actions: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, pair[1], 3)

        var attributes: posix_spawnattr_t? = nil
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // The host ignores SIGPIPE, and ignored signals survive exec; the runner gets defaults back,
        // so it dies quietly if it ever writes to a host that is gone.
        var defaults = sigset_t()
        sigemptyset(&defaults)
        sigaddset(&defaults, SIGPIPE)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        var unblocked = sigset_t()
        sigemptyset(&unblocked)
        posix_spawnattr_setsigmask(&attributes, &unblocked)
        posix_spawnattr_setflags(
            &attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

        let path = executable.path(percentEncoded: false)
        var spawned: pid_t = 0
        let argv: [UnsafeMutablePointer<CChar>?] = [strdup(path), nil]
        let envp: [UnsafeMutablePointer<CChar>?] = [nil]
        let status = posix_spawn(&spawned, path, &actions, &attributes, argv, envp)
        argv.forEach { free($0) }
        close(pair[1])
        guard status == 0 else {
            host.close()
            throw .spawn(status)
        }
        pid = spawned
        socket = host
        let chunks = host.chunks(threadName: "script runner \(spawned)")
        Task { await self.read(chunks) }
    }

    /// Reads until the runner's side closes: it exited, or was ended.
    private func read(_ chunks: AsyncStream<Data>) async {
        for await chunk in chunks {
            do {
                pending += try buffer.append(chunk)
            } catch {
                Log.script.error("Code mode sent a line over the size limit")
                break
            }
            wake()
        }
        closed = true
        wake()
    }

    private func wake() {
        waiting?.resume()
        waiting = nil
    }

    deinit {
        socket.close()
    }

    /// Sends a line. Returns false when the runner is gone.
    func send(_ line: ToRunner) -> Bool {
        let data: Data
        do {
            data = try WireCoding.encodeLine(line)
        } catch {
            Log.script.fault("Cannot encode a line for code mode: \(error, privacy: .public)")
            return false
        }
        runningSince = .now
        return socket.writeAll(data)
    }

    /// The runner's next line; nil once it has exited or sent something unreadable.
    func next() async -> FromRunner? {
        while pending.isEmpty {
            if closed { return nil }
            await withCheckedContinuation { waiting = $0 }
        }
        let line = pending.removeFirst()
        do {
            let decoded = try WireCoding.decode(FromRunner.self, from: line)
            if case .console = decoded {} else { runningSince = nil }
            return decoded
        } catch {
            Log.script.error("Code mode sent an unreadable line: \(error, privacy: .public)")
            return nil
        }
    }

    /// How long the runner has been running code without calling the host, if it is.
    func runningFor(at now: ContinuousClock.Instant) -> Duration? {
        runningSince.map { now - $0 }
    }

    /// Its physical memory footprint, as Activity Monitor's Memory column counts it.
    func memory() -> UInt64 {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return status == 0 ? info.ri_phys_footprint : 0
    }

    /// Ends the process at once. JavaScriptCore gives no way to stop code from outside, so this is
    /// the only way, and it is always safe: the runner holds nothing but variables.
    func kill() {
        guard !reaped else { return }
        Darwin.kill(pid, SIGKILL)
    }

    /// Ends the process if it is still running and collects it, so no zombie is left behind.
    func end() {
        kill()
        socket.shutdown()
        guard !reaped else { return }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
        reaped = true
    }
}

enum RunnerError: Error, Equatable {
    case spawn(Int32)
}
