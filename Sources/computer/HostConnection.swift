// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
import Foundation
import Wire

/// One open connection to the host. Blocking I/O with timeouts from the call's deadline: the CLI
/// does one thing at a time, and a hung host must never outlive the agent's shell.
final class HostConnection {
    private let descriptor: Int32
    private(set) var healthy = true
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

    init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        close(descriptor)
    }

    var canReuse: Bool {
        guard healthy else { return false }
        var byte: UInt8 = 0
        let count = recv(descriptor, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
        guard count < 0, errno == EAGAIN || errno == EWOULDBLOCK else { return false }
        return true
    }

    /// Sends one request and waits for its reply until the deadline.
    func call<Value: Sendable & Equatable & Codable>(
        _ request: Request, expecting: Value.Type, deadline: Deadline
    ) -> Result<Value, Problem> {
        guard healthy else { return .failure(Self.broken) }
        // Retire this channel on failure. The host can execute a complete line before replying.
        healthy = false
        defer { if !healthy { Descriptor(descriptor).shutdown() } }
        lastID += 1
        let line: Data
        do {
            line = try WireCoding.encodeLine(RequestEnvelope(id: lastID, request: request))
        } catch {
            return .failure(Self.broken)
        }
        guard Descriptor(descriptor).writeAll(line, beforeWrite: { applyDeadline(deadline) }) else {
            return .failure(Self.broken)
        }
        guard let reply = readLine(until: deadline) else { return .failure(Self.unanswered(request)) }
        do {
            let envelope = try WireCoding.decode(ReplyEnvelope<Value>.self, from: reply)
            guard envelope.id == lastID else {
                if envelope.id == nil, case .failure = envelope.outcome { return envelope.outcome }
                return .failure(Self.unanswered(request))
            }
            healthy = true
            return envelope.outcome
        } catch {
            return .failure(Self.unanswered(request))
        }
    }

    private static func unanswered(_ request: Request) -> Problem {
        switch request {
        case .hello, .doctor: return broken
        case .run(let run) where !run.lines.contains(where: { $0.command.acts }): return broken
        default:
            return Problem(
                .outcomeUnknown,
                detail: "The command was sent, but Front Desk did not return a readable reply. "
                    + "Check the current state before repeating the command.",
                effect: .unknown)
        }
    }

    private func applyDeadline(_ deadline: Deadline) -> Bool {
        let remaining = deadline.remaining
        guard remaining > .zero else { return false }
        let (seconds, attoseconds) = remaining.components
        var timeout = timeval(
            tv_sec: Int(seconds), tv_usec: Int32(max(seconds == 0 ? 1 : 0, attoseconds / 1_000_000_000_000)))
        let size = socklen_t(MemoryLayout<timeval>.size)
        return setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, size) == 0
            && setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, size) == 0
    }

    /// The next line from the host, or nil on end of file, an error or the deadline
    /// (`SO_RCVTIMEO` makes `read` fail with `EAGAIN`).
    private func readLine(until deadline: Deadline) -> Data? {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var lines = LineBuffer()
        while applyDeadline(deadline) {
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            do {
                let replies = try lines.append(Data(buffer[0..<count]))
                if !replies.isEmpty {
                    guard replies.count == 1, buffer[count - 1] == WireCoding.newline else { return nil }
                    return replies[0]
                }
            } catch {
                return nil
            }
        }
        return nil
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
