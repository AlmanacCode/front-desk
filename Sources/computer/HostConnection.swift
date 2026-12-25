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
        let uncertainEffect: Problem.Effect = Self.canChangeApp(request) ? .unknown : .none
        guard applyDeadline(deadline) else {
            failed = true
            return .failure(Self.timedOut(effect: .none))
        }
        guard Descriptor(descriptor).writeAll(line) else {
            let writeErrno = errno
            failed = true
            if sleep.slept { return .failure(.interruptedBySleep(effect: .none)) }
            if writeErrno == EAGAIN || writeErrno == EWOULDBLOCK {
                return .failure(Self.timedOut(effect: .none))
            }
            return .failure(Self.broken)
        }
        let reply: Data
        switch readLine() {
        case .line(let data):
            reply = data
        case .timedOut:
            failed = true
            if sleep.slept { return .failure(.interruptedBySleep(effect: uncertainEffect)) }
            return .failure(Self.timedOut(effect: uncertainEffect))
        case .broken:
            failed = true
            if sleep.slept { return .failure(.interruptedBySleep(effect: uncertainEffect)) }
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

    private enum ReadOutcome {
        case line(Data)
        case timedOut
        case broken
    }

    private static func canChangeApp(_ request: Request) -> Bool {
        switch request {
        case .evaluate:
            return true
        case .run(let run):
            return run.lines.contains { line in
                if case .app = line.command { return true }
                return line.command.acts
            }
        case .browser(let browser):
            return browser.action.acts
        default:
            return false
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

    /// The next line from the host, `.timedOut` on `SO_RCVTIMEO` (`EAGAIN`/`EWOULDBLOCK`),
    /// or `.broken` on EOF, socket error, or an unreadable frame.
    private func readLine() -> ReadOutcome {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0 {
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == EWOULDBLOCK { return .timedOut }
                return .broken
            }
            guard count > 0 else { return .broken }
            do {
                if let line = try lines.append(Data(buffer[0..<count])).first { return .line(line) }
            } catch {
                return .broken
            }
        }
    }

    private static func timedOut(effect: Problem.Effect) -> Problem {
        Problem(
            .deadlineReached,
            detail: effect == .unknown
                ? "The command reached its time limit before finishing. \(Product.name) is still running — check state before repeating it."
                : "The command reached its time limit before finishing. \(Product.name) is still running — retry or shorten the wait.",
            effect: effect)
    }

    /// The host closed the connection or sent something this CLI cannot read.
    private static var broken: Problem {
        Problem(
            .computerNotRunning,
            detail: "\(Product.name) stopped answering, so the command may not have finished. "
                + "Run `computer doctor` and tell the user what it says.")
    }
}
