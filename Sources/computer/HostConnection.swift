// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
import Foundation
import Wire

/// One open connection to the host. Blocking I/O with timeouts from the call's deadline: the CLI
/// does one thing at a time, and a hung host must never outlive the agent's shell.
final class HostConnection {
    private let descriptor: Int32
    private var failed = false
    private var lines = LineBuffer()
    private var lastID = 0

    enum Opening {
        case connected(HostConnection)
        /// `EPERM` or `EACCES`: an agent sandbox refused the connection.
        case refusedBySandbox
        /// No socket, or nobody listening on it.
        case notListening
    }

    static func open(_ address: UnixSocketAddress) -> Opening {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return .notListening }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let connected = address.withSockaddr { connect(descriptor, $0, $1) }
        guard connected == 0 else {
            let reason = errno
            close(descriptor)
            return reason == EPERM || reason == EACCES ? .refusedBySandbox : .notListening
        }
        return .connected(HostConnection(descriptor: descriptor))
    }

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    var isOpen: Bool { !failed && !Descriptor(descriptor).peerClosed() }

    deinit {
        close(descriptor)
    }

    /// Sends one request and waits for its reply until the deadline.
    func call<Value: Sendable & Equatable & Codable>(
        _ request: Request, expecting: Value.Type, deadline: Deadline
    ) -> Result<Value, Problem> {
        lastID += 1
        let line: Data
        do {
            line = try WireCoding.encodeLine(RequestEnvelope(id: lastID, request: request))
        } catch {
            return .failure(Self.broken)
        }
        let sleep = SleepTiming()
        guard applyDeadline(deadline) else {
            failed = true
            return .failure(Self.broken)
        }
        guard Descriptor(descriptor).writeAll(line), let reply = readLine() else {
            failed = true
            if sleep.slept {
                let canChangeApp: Bool
                switch request {
                case .evaluate: canChangeApp = true
                case .run(let run):
                    canChangeApp = run.lines.contains { line in
                        if case .app = line.command { return true }
                        return line.command.acts
                    }
                default: canChangeApp = false
                }
                return .failure(.interruptedBySleep(effect: canChangeApp ? .unknown : .none))
            }
            return .failure(Self.broken)
        }
        do {
            let envelope = try WireCoding.decode(ReplyEnvelope<Value>.self, from: reply)
            guard envelope.id == lastID else {
                failed = true
                if envelope.id == nil, case .failure = envelope.outcome { return envelope.outcome }
                return .failure(Self.broken)
            }
            return envelope.outcome
        } catch {
            failed = true
            return .failure(Self.broken)
        }
    }

    private func applyDeadline(_ deadline: Deadline) -> Bool {
        let remaining = deadline.remaining
        guard remaining > .zero else { return false }
        let (seconds, attoseconds) = remaining.components
        var timeout = timeval(tv_sec: Int(seconds), tv_usec: Int32(attoseconds / 1_000_000_000_000))
        let size = socklen_t(MemoryLayout<timeval>.size)
        return setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, size) == 0
            && setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, size) == 0
    }

    /// The next line from the host, or nil on end of file, an error or the deadline
    /// (`SO_RCVTIMEO` makes `read` fail with `EAGAIN`).
    private func readLine() -> Data? {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            do {
                if let line = try lines.append(Data(buffer[0..<count])).first { return line }
            } catch {
                return nil
            }
        }
    }

    /// The host closed the connection, stopped answering within the deadline, or sent something
    /// this CLI cannot read.
    private static var broken: Problem {
        Problem(
            .computerNotRunning,
            detail: "Front Desk stopped answering, so the command may not have finished. "
                + "Run `computer doctor` and tell the user what it says.")
    }
}
