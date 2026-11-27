// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// `computer setup`: offer a route into setup for the user and return at once. An agent runs it
/// only when the user said yes after `setup_declined`.
public struct SetupRequest: Sendable, Equatable, Codable {
    public init() {}
}

public struct SetupReply: Sendable, Equatable, Codable {
    /// The host's plain words, which the CLI prints as they are.
    public let output: String

    public init(output: String) {
        self.output = output
    }
}
