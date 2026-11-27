// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Foundation

/// The practice agent: writes the postcard through the `computer` command, exactly as any agent
/// would, and tells setup on standard output what it just did, one word per line.
@MainActor
final class PracticeAgent {
    private let computer: URL
    private let bundleID: String
    private let recipient: String
    private let postcard: Postcard

    /// The exit statuses of `computer` the agent acts on.
    private enum Status {
        static let done: Int32 = 0
        static let runAgain: Int32 = 75
        static let userStopped: Int32 = 81
        static let mayHaveRun: Int32 = 82
    }

    init(computer: URL, bundleID: String, recipient: String, postcard: Postcard) {
        self.computer = computer
        self.bundleID = bundleID
        self.recipient = recipient
        self.postcard = postcard
    }

    func run() async {
        guard await step("app", bundleID) else { return }
        tell("writing")
        for command in [["type", "Dear \(recipient),"], ["key", "Return"], ["type", "Your Mac is ready."]] {
            guard await step(command) else { return }
        }
        tell("greeted")
        // Setup's window slides over the postcard now; the writing goes on behind it.
        guard await pause(Timing.coverSlide) else { return }
        for command in [["key", "Return"], ["key", "Return"], ["type", "P.S. This works behind your windows too."]] {
            guard await step(command) else { return }
        }
        guard await step("key", "Return") else { return }
        tell("underline")
        for _ in 0..<Limits.underlineSteps {
            guard await step("type", "~~") else { return }
        }
        tell("failed never-stopped")
    }

    private func step(_ arguments: String...) async -> Bool {
        await step(arguments)
    }

    /// Runs one command. A Stop ends the practice happily; the user using the postcard means
    /// wait and run it again, as the command's own help says.
    /// A command that may or may not have run is run again once: a Stop that landed mid-way then
    /// answers as a Stop, and a doubled "~~" on a practice postcard harms nothing.
    private func step(_ arguments: [String]) async -> Bool {
        var unsure = 0
        while true {
            let status = await computer(arguments)
            switch status {
            case Status.done:
                return true
            case Status.runAgain:
                guard await pause(Timing.runAgain) else { return false }
            case Status.mayHaveRun where unsure + 1 < Limits.unsureInARow:
                unsure += 1
            case Status.userStopped:
                postcard.postmark("Stopped")
                tell("stopped")
                return false
            default:
                tell("failed \(arguments.first ?? "command") \(status)")
                return false
            }
        }
    }

    private func computer(_ arguments: [String]) async -> Int32 {
        let process = Process()
        process.executableURL = computer
        process.arguments = arguments
        // The practice agent is its own conversation, whatever shell started Front Desk.
        var environment = ProcessInfo.processInfo.environment
        for variable in ["T3CODE_THREAD_ID", "CODEX_THREAD_ID", "CLAUDE_CODE_SESSION_ID"] {
            environment[variable] = nil
        }
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return await withCheckedContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: -1)
            }
        }
    }

    private func pause(_ duration: Duration) async -> Bool {
        do {
            try await Task.sleep(for: duration)
            return true
        } catch {
            return false
        }
    }

    private func tell(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }
}
