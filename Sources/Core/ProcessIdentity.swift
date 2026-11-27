// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// One process, for as long as it runs: its pid and the moment it started. A pid alone is reused
/// once its process exits; with the start time, a new process can never be taken for an old one.
public struct ProcessIdentity: Sendable, Hashable, Codable, CustomStringConvertible {
    public let pid: Int32
    /// Microseconds since 1970, as the kernel records the start.
    public let startMicroseconds: Int64

    public init(pid: Int32, startMicroseconds: Int64) {
        self.pid = pid
        self.startMicroseconds = startMicroseconds
    }

    public var description: String { "\(pid).\(startMicroseconds)" }
}
