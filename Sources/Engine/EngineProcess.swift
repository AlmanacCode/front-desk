// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Darwin
import Foundation
import Wire
import os

/// One running child: its pid, the pipe to its stdin and the proxy's MCP replies. Spawned with
/// `POSIX_SPAWN_CLOEXEC_DEFAULT`, so no descriptor of the host's (the listening socket above all)
/// leaks into it, and reaped by a thread of its own, so no zombie outlives it.
final class EngineProcess: Sendable {
    let pid: pid_t
    /// Chunks of the child's stdout; finishes when the child closes it (exits or crashes).
    let output: AsyncStream<Data>
    private let input: Descriptor
    private let outputDescriptor: Descriptor
    /// Set once the child has exited and before it is reaped. While the zombie exists its pid
    /// cannot be reused, so a signal sent under this lock never reaches an unrelated process.
    private let exited = OSAllocatedUnfairLock(initialState: false)

    init(_ launch: EngineLaunch, role: EngineLaunch.Role) throws(EngineError) {
        if role == .daemon { try Self.prepareHome(for: launch) }
        let stdin = try Self.makePipe()
        let stdout = try Self.makePipe()

        var actions: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, stdin.read, STDIN_FILENO)
        if role == .proxy {
            posix_spawn_file_actions_adddup2(&actions, stdout.write, STDOUT_FILENO)
        } else {
            posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
        }
        // Upstream's unstructured diagnostics can contain app content and local file paths.
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)

        var attributes: posix_spawnattr_t? = nil
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // The host ignores SIGPIPE, and ignored signals survive exec; the child gets defaults back.
        var defaults = sigset_t()
        sigemptyset(&defaults)
        sigaddset(&defaults, SIGPIPE)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        var unblocked = sigset_t()
        sigemptyset(&unblocked)
        posix_spawnattr_setsigmask(&attributes, &unblocked)
        posix_spawnattr_setflags(
            &attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

        let arguments = [launch.executable.path(percentEncoded: false)] + launch.arguments(role)
        let environment = launch.environment(role).map { "\($0.key)=\($0.value)" }.sorted()
        var spawned: pid_t = 0
        let status = Self.withCStrings(arguments) { argv in
            Self.withCStrings(environment) { envp in
                posix_spawn(&spawned, arguments[0], &actions, &attributes, argv, envp)
            }
        }
        close(stdin.read)
        close(stdout.write)
        guard status == 0 else {
            close(stdin.write)
            close(stdout.read)
            throw .unavailable(reason: "posix_spawn failed: \(String(cString: strerror(status)))")
        }

        pid = spawned
        input = Descriptor(stdin.write)
        outputDescriptor = Descriptor(stdout.read)
        output = outputDescriptor.chunks(threadName: "engine output \(spawned)")
        startReaper()
    }

    /// The task reading `output` holds this process until the stream finishes, so the reader thread
    /// is done with the descriptor before it is closed here.
    deinit {
        input.close()
        outputDescriptor.close()
    }

    /// Writes one framed message. Fails with `.crashed` when the child has closed its stdin.
    func send(_ line: Data) throws(EngineError) {
        guard input.writeAll(line) else { throw .crashed }
    }

    /// Ends the child: SIGTERM now, SIGKILL after `Timing.engineExitGrace` if it is still there.
    /// A child stuck inside an accessibility call may never handle SIGTERM.
    func terminate() {
        signal(SIGTERM)
        let grace = DispatchTime.now() + Timing.engineExitGrace.timeInterval
        DispatchQueue.global().asyncAfter(deadline: grace) { [self] in signal(SIGKILL) }
    }

    private func signal(_ number: Int32) {
        exited.withLock { exited in
            if !exited { kill(pid, number) }
        }
    }

    private func startReaper() {
        let pid = pid
        let exited = exited
        let thread = Thread {
            var info = siginfo_t()
            // Wait without reaping, mark the exit, then reap: see `exited`.
            while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) == -1 && errno == EINTR {}
            exited.withLock { $0 = true }
            var status: Int32 = 0
            while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
            Log.engine.info("Engine process \(pid, privacy: .public) exited with status \(status, privacy: .public)")
        }
        thread.name = "engine reaper \(pid)"
        thread.start()
    }

    private static func makePipe() throws(EngineError) -> (read: Int32, write: Int32) {
        var descriptors: [Int32] = [0, 0]
        guard pipe(&descriptors) == 0 else {
            throw .unavailable(reason: "pipe failed: \(String(cString: strerror(errno)))")
        }
        descriptors.forEach { Descriptor($0).closeOnExec() }
        return (descriptors[0], descriptors[1])
    }

    static func prepareHome(
        for launch: EngineLaunch, userHome: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws(EngineError) {
        do {
            let files = FileManager.default
            try files.createDirectory(
                at: launch.home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data(launch.policy.utf8).write(to: launch.policyFile, options: .atomic)
            launch.prepareCursorPreferences()
            if #available(macOS 15, *) {
                // The native capture check resolves this macOS-owned file against HOME. Keep
                // settings private while letting it see the current recording-consent decision.
                let path = "Library/Group Containers/group.com.apple.replayd/ScreenCaptureApprovals.plist"
                let source = userHome.appending(path: path).path(percentEncoded: false)
                let destination = launch.home.appending(path: path)
                try files.createDirectory(
                    at: destination.deletingLastPathComponent(), withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
                let link = destination.path(percentEncoded: false)
                if symlink(source, link) != 0 {
                    guard errno == EEXIST, try files.destinationOfSymbolicLink(atPath: link) == source else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                }
            }
        } catch {
            throw .unavailable(reason: "cannot prepare the engine home: \(error)")
        }
        // Without the link only per-user apps go missing from the installed list; the rest works.
        do {
            try launch.linkUserApplications()
        } catch {
            Log.engine.error("Could not link the user's Applications folder: \(error, privacy: .public)")
        }
    }

    /// Calls `body` with a NULL-terminated C array of copies of `strings`, freed afterwards.
    private static func withCStrings<Result>(
        _ strings: [String], _ body: ([UnsafeMutablePointer<CChar>?]) -> Result
    ) -> Result {
        let pointers = strings.map { strdup($0) } + [nil]
        defer { pointers.forEach { free($0) } }
        return body(pointers)
    }
}
