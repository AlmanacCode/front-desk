// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// `computer js <code>`: run JavaScript in the session's code-mode context, whose variables survive
/// between calls. The reply is a `RunReply`, as for a batch, with the final expression's `value`.
public struct EvaluateRequest: Sendable, Equatable, Codable {
    /// Absent when the agent's shell names no conversation; the host then keys the session by the
    /// calling agent's process.
    public let session: SessionKey?
    public let shell: AgentShell
    public let deadline: Deadline
    public let code: String
    public let pdf: String?
    public let pdfOutput: String?

    public init(
        session: SessionKey?, shell: AgentShell, deadline: Deadline, code: String, pdf: String? = nil,
        pdfOutput: String? = nil
    ) {
        self.session = session
        self.shell = shell
        self.deadline = deadline
        self.code = code
        self.pdf = pdf
        self.pdfOutput = pdfOutput
    }

    /// About 25,000 tokens. Longer code is a program to write to a file and run some other way,
    /// not a step an agent takes in an app.
    public static let maximumCodeCharacters = 100_000
}

/// `computer js --reset`: forget the session's JavaScript variables. Apps, windows, element IDs and
/// what the agent last saw are untouched.
public struct ForgetRequest: Sendable, Equatable, Codable {
    public let session: SessionKey?

    public init(session: SessionKey?) {
        self.session = session
    }
}

public struct ForgetReply: Sendable, Equatable, Codable {
    /// The host's plain-words rendering, which the CLI prints as it is.
    public let output: String

    public init(output: String) {
        self.output = output
    }
}
