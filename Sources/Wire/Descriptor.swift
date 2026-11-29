// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
public import Foundation

/// A file descriptor the host reads and writes with plain POSIX calls: a client's socket or a
/// child's pipe. Not `FileHandle`, whose reading methods raise Objective-C exceptions on errors
/// such as a reset connection, which Swift cannot catch.
public struct Descriptor: Sendable, Equatable {
    public let rawValue: Int32

    public init(_ rawValue: Int32) {
        self.rawValue = rawValue
    }

    /// Reads on a thread of its own until end of file or an error, yielding each chunk. The thread
    /// blocks in `read`, so it never holds a thread of Swift's cooperative pool. The descriptor is
    /// not closed: the owner closes it once the stream has finished, never earlier, because a closed
    /// number can be reused at once by another open. To stop reading early, call `shutdown()`.
    public func chunks(threadName: String) -> AsyncStream<Data> {
        let (stream, continuation) = AsyncStream.makeStream(of: Data.self)
        let descriptor = rawValue
        let thread = Thread {
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            while true {
                let count = read(descriptor, &buffer, buffer.count)
                if count > 0 {
                    continuation.yield(Data(buffer[0..<count]))
                } else if count < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
            continuation.finish()
        }
        thread.name = threadName
        thread.start()
        return stream
    }

    /// Writes all of `data`, across partial writes. Returns false when the other end is gone
    /// (`EPIPE`; the host ignores SIGPIPE, so a dead peer cannot kill it).
    public func writeAll(_ data: Data, beforeWrite: () -> Bool = { true }) -> Bool {
        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return true }
            var offset = 0
            while offset < bytes.count {
                guard beforeWrite() else { return false }
                let written = write(rawValue, base + offset, bytes.count - offset)
                if written > 0 {
                    offset += written
                } else if written < 0 && errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
    }

    /// Whether the other end of a socket has closed its side, looked at without taking any data:
    /// end of file stays readable, so this works while another thread reads the same socket.
    public func peerClosed() -> Bool {
        var byte: UInt8 = 0
        return recv(rawValue, &byte, 1, MSG_PEEK | MSG_DONTWAIT) == 0
    }

    /// Marks the descriptor close-on-exec, so no child process inherits it.
    public func closeOnExec() {
        _ = fcntl(rawValue, F_SETFD, FD_CLOEXEC)
    }

    /// Ends both directions of a socket, which wakes a thread blocked reading it.
    public func shutdown() {
        _ = Darwin.shutdown(rawValue, SHUT_RDWR)
    }

    public func close() {
        _ = Darwin.close(rawValue)
    }
}
