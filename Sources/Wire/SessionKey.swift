// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// Which conversation a call belongs to. The host keeps everything an agent built up (its apps,
/// later its element IDs) under this key. It is a claim, not an identity: any program can send
/// any key, so Stop also binds to the calling process, which a program cannot choose.
public struct SessionKey: Sendable, Hashable, Codable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }

    /// The key an agent shell's environment names, most specific conversation first. T3 Code's
    /// thread wins inside T3 Code because it is the conversation the user sees, and it outlives a
    /// restart of the agent inside it. Nil when no variable is set (Gemini CLI, a plain terminal):
    /// the host then keys the session by the calling agent's process.
    ///
    /// `COMPUTER_SESSION` is honoured only when `allowOverride` is true, which only debug builds
    /// pass, for tests. A release `computer` never sends it, so an agent cannot pick a fresh key to
    /// step around Stop by setting a variable.
    public static func fromEnvironment(_ environment: [String: String], allowOverride: Bool) -> SessionKey? {
        if allowOverride, let key = nonEmpty(environment["COMPUTER_SESSION"]) {
            return SessionKey("debug:\(key)")
        }
        // Each source has its own prefix, so a Codex thread and a Claude session that happen to
        // share an ID never share a session.
        let sources = [
            ("T3CODE_THREAD_ID", "t3"),
            ("CODEX_THREAD_ID", "codex"),
            ("CLAUDE_CODE_SESSION_ID", "claude"),
            ("ANTIGRAVITY_CONVERSATION_ID", "antigravity"),
        ]
        for (variable, prefix) in sources {
            if let value = nonEmpty(environment[variable]) {
                return SessionKey("\(prefix):\(value)")
            }
        }
        return nil
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
