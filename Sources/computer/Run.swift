// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Wire

/// Sends one call (a command or a batch) to the host and prints what it answered: the output on
/// stdout, a Problem on stderr, and the exit status for that Problem.
struct Run {
    let output: Output
    let shell: AgentShell
    let deadline: Deadline
    let session: SessionKey?
    let lines: [BatchLine]

    func run() async -> Int32 {
        let started = ContinuousClock.now
        var connectedAt: ContinuousClock.Instant?
        var repliedAt: ContinuousClock.Instant?
        defer {
            if CLITrace.enabled {
                let finished = ContinuousClock.now
                let connected = connectedAt ?? finished
                let replied = repliedAt ?? finished
                let trace =
                    "timing cli connect \(Self.ms(connected - started)) ms; "
                    + "request \(Self.ms(replied - connected)) ms; output \(Self.ms(finished - replied)) ms\n"
                FileHandle.standardError.write(Data(trace.utf8))
            }
        }
        guard let app = AppInstall.enclosingThisExecutable() else { return output.fail(HostClient.notInsideApp) }
        let connection: HostConnection
        switch await HostClient(app: app, deadline: deadline, shell: shell).connect() {
        case .success(let connected): connection = connected
        case .failure(let problem): return output.fail(problem)
        }
        connectedAt = .now
        let request = RunRequest(
            session: session, shell: shell, deadline: deadline.earlier(by: Timing.replyGrace), lines: lines)
        let result = connection.call(.run(request), expecting: RunReply.self, deadline: deadline)
        repliedAt = .now
        switch result {
        case .failure(let problem): return output.fail(problem)
        case .success(let reply): return Self.show(Self.export(reply, for: lines), output)
        }
    }

    private static func ms(_ duration: Duration) -> Int {
        Int((duration.timeInterval * 1000).rounded())
    }

    /// Export with the invoking process's permissions. The host writes only into its own cache.
    static func export(_ reply: RunReply, for lines: [BatchLine]) -> RunReply {
        guard let captures = reply.exports else { return reply }
        let destinations = lines.prefix(reply.ran.count).compactMap { line -> String? in
            if case .screenshot(let file) = line.command { return file }
            return nil
        }
        var text = reply.output
        var screenshot = reply.screenshot
        var exportProblem: Problem?
        for (capture, path) in zip(captures, destinations) {
            let source = URL(filePath: capture.path)
            let destination = URL(filePath: path)
            do {
                try FileManager.default.copyItem(at: source, to: destination)
                let exported = destination.path(percentEncoded: false)
                text = text.replacingOccurrences(of: ": " + capture.path + " (", with: ": " + exported + " (")
                if screenshot == capture {
                    screenshot = ScreenshotFile(
                        path: exported, width: capture.width, height: capture.height, notice: capture.notice)
                }
            } catch  where DiskSpace.exhausted(error) {
                exportProblem = .diskFull(effect: .partial)
            } catch {
                if exportProblem == nil {
                    exportProblem = Problem(
                        .invalidCommand,
                        detail:
                            "Could not export a screenshot. Read the cache path above or choose a new, writable destination.",
                        effect: .partial)
                }
            }
        }
        let problem = reply.problem ?? exportProblem
        return RunReply(output: text, ran: reply.ran, screenshot: screenshot, problem: problem, value: reply.value)
    }

    /// Prints a call's reply and returns the exit status: a batch's and a `js` call's alike.
    static func show(_ reply: RunReply, _ output: Output) -> Int32 {
        let pictures = (reply.images ?? []).map { image in
            "Screenshot: \(image.file.path) (\(image.file.width)×\(image.file.height) pixels)."
        }
        let text = ([reply.output] + pictures).filter { !$0.isEmpty }.joined(separator: "\n")
        if output.json {
            output.result(JSONOutput(reply, text: text), text: text)
            if let problem = reply.problem { return problem.exitStatus }
            return 0
        }
        if !text.isEmpty { output.text(text) }
        guard let problem = reply.problem else { return 0 }
        return output.fail(problem)
    }

    /// `--json`: the same text as text mode, so the two never drift, plus the structured fields.
    struct JSONOutput: Encodable {
        let ok: Bool
        let output: String
        let ran: [String]
        let screenshot: ScreenshotFile?
        let problem: Problem?
        /// `js` only: the final expression's value.
        let value: JSONValue?

        init(_ reply: RunReply, text: String) {
            ok = reply.problem == nil
            output = text
            ran = reply.ran
            screenshot = reply.screenshot
            problem = reply.problem
            value = reply.value
        }
    }
}
