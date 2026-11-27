// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// What the reading-and-input child says about itself when asked.
public struct EngineHealth: Sendable, Equatable {
    /// The upstream release it was built from.
    public let version: String
    /// The upstream source commit, when the build recorded one.
    public let commit: String?
    /// Whether macOS counts the child as part of the host app, so the host's switches cover it.
    /// False when the host was started the wrong way (from Terminal, say), and then nothing the
    /// child does is attributed to us.
    public let attributedToHost: Bool

    public init(version: String, commit: String?, attributedToHost: Bool) {
        self.version = version
        self.commit = commit
        self.attributedToHost = attributedToHost
    }
}
