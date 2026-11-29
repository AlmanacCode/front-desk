// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// One call from an agent: a single command, or a batch of them, run in order until one fails.
public struct RunRequest: Sendable, Equatable, Codable {
    /// Absent when the agent's shell names no conversation; the host then keys the session by the
    /// calling agent's process.
    public let session: SessionKey?
    public let shell: AgentShell
    public let deadline: Deadline
    public let lines: [BatchLine]

    public init(session: SessionKey?, shell: AgentShell, deadline: Deadline, lines: [BatchLine]) {
        self.session = session
        self.shell = shell
        self.deadline = deadline
        self.lines = lines
    }
}

/// What a call printed. The reply is a success on the wire even when a line failed: the text an
/// agent needs then (which lines ran, the current state) travels with the Problem, which is in
/// `problem`. Failures that prevent running anything at all are wire errors instead.
public struct RunReply: Sendable, Equatable, Codable {
    /// The call's text, in display order.
    public let output: String
    /// The lines that ran, as typed.
    public let ran: [String]
    /// The screenshot the call took, if any.
    public let screenshot: ScreenshotFile?
    /// Captures from successful CLI lines with an export destination, in line order.
    public let exports: [ScreenshotFile]?
    /// Code mode only: base64 JPEGs the script emitted, in capture order.
    public let images: [ScriptImage]?
    /// Why the call stopped early.
    public let problem: Problem?
    /// Code mode only: the value of the code's final expression, as JSON. Absent when it had none.
    public let value: JSONValue?

    public init(
        output: String, ran: [String], screenshot: ScreenshotFile? = nil, problem: Problem? = nil,
        value: JSONValue? = nil, exports: [ScreenshotFile]? = nil, images: [ScriptImage]? = nil
    ) {
        self.output = output
        self.ran = ran
        self.screenshot = screenshot
        self.exports = exports
        self.images = images
        self.problem = problem
        self.value = value
    }
}

/// A JPEG of one window, in the session's cache folder.
public struct ScreenshotFile: Sendable, Equatable, Codable {
    public let path: String
    public let width: Int
    public let height: Int
    /// When the picture is useful to read but does not show where input can land.
    public let notice: String?

    public init(path: String, width: Int, height: Int, notice: String? = nil) {
        self.path = path
        self.width = width
        self.height = height
        self.notice = notice
    }
}
