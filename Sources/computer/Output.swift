// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Wire

/// Prints results on stdout and Problems on stderr, as plain text or, with `--json`, as JSON.
struct Output {
    let json: Bool

    func text(_ text: String) {
        FileHandle.standardOutput.write(Data((text + "\n").utf8))
    }

    /// Prints a structured result: its JSON with `--json`, else `text`.
    func result(_ value: some Encodable, text: String) {
        guard json else { return self.text(text) }
        self.text(encoded(value) ?? text)
    }

    /// Prints the Problem and returns the exit status for it.
    func fail(_ problem: Problem) -> Int32 {
        FileHandle.standardError.write(Data((line(for: problem) + "\n").utf8))
        return problem.exitStatus
    }

    /// `error: <detail> [<type>]`, or with `--json` the whole Problem.
    func line(for problem: Problem) -> String {
        let plain = "error: \(problem.detail) [\(problem.type.rawValue)]" + Self.reasonSuffix(problem)
        return json ? encoded(problem) ?? plain : plain
    }

    static func reasonSuffix(_ problem: Problem) -> String {
        guard problem.type == .internalError, let reason = problem.context["reason"]?.stringValue else {
            return String()
        }
        return " (reason: \(reason))"
    }

    private func encoded(_ value: some Encodable) -> String? {
        do {
            var line = try WireCoding.encodeLine(value)
            line.removeLast()
            return String(decoding: line, as: UTF8.self)
        } catch {
            return nil
        }
    }
}
