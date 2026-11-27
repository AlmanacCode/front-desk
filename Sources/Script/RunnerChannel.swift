// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
import Foundation
import Wire

/// The runner's one connection: the socket it inherits from the host as fd 3, read and written
/// with blocking calls. The runner does one thing at a time, so it needs no concurrency at all.
/// When the host goes away the runner has nothing left to do and exits.
final class RunnerChannel {
    private let descriptor: Descriptor
    private var buffer = LineBuffer()
    private var pending: [Data] = []

    init(_ descriptor: Descriptor) {
        self.descriptor = descriptor
    }

    /// The host's next line; nil when the host closed the socket.
    func receive() -> ToRunner? {
        var bytes = [UInt8](repeating: 0, count: 64 * 1024)
        while pending.isEmpty {
            let count = read(descriptor.rawValue, &bytes, bytes.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            do {
                pending += try buffer.append(Data(bytes[0..<count]))
            } catch {
                return nil
            }
        }
        let line = pending.removeFirst()
        do {
            return try WireCoding.decode(ToRunner.self, from: line)
        } catch {
            return nil
        }
    }

    func send(_ line: FromRunner) {
        do {
            guard descriptor.writeAll(try WireCoding.encodeLine(line)) else { exit(0) }
        } catch {
            // Every value the runner sends is a plain Codable struct; encoding cannot fail.
            exit(70)
        }
    }

    /// Sends a call and waits for its answer. A host that hangs up mid-call has ended this runner.
    func ask(_ call: ScriptCall) -> ScriptAnswer {
        send(.call(call: call))
        guard case .answer(let answer) = receive() else { exit(0) }
        return answer
    }
}
