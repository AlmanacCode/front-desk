// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// `computer end`: release this session's apps now. Optional for agents; the host releases them
/// after a minute without calls anyway.
public struct EndRequest: Sendable, Equatable, Codable {
    /// Absent when the agent's shell names no conversation; the host then keys the session by the
    /// calling agent's process.
    public let session: SessionKey?

    public init(session: SessionKey?) {
        self.session = session
    }
}

public struct EndReply: Sendable, Equatable, Codable {
    /// The names of the apps that were released, in the order the session took them.
    public let released: [String]
    /// The host's plain-words rendering, which the CLI prints as it is.
    public let output: String

    public init(released: [String], output: String) {
        self.released = released
        self.output = output
    }
}
