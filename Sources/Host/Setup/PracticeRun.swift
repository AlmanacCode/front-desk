// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import Observation

/// Watch it work: the practice agent writes a postcard through the real path (the `computer`
/// command, this host, the agent cursor), keeps going once the postcard is behind setup's window,
/// and is stopped by the user. The Practice app is the agent and the postcard both, so its tag is
/// verified like any agent's, and Front Desk itself is never something an agent touches.
@MainActor
@Observable
final class PracticeRun {
    enum Stage: Equatable {
        case starting
        /// The cursor is writing the greeting.
        case writing
        /// The postcard is behind setup's window and the writing goes on.
        case covered
        /// The long underline is running: time to stop it.
        case stopPrompt
        case stopped
        /// The practice could not run, and why. The second failure offers Skip.
        case failed(Failure, attempts: Int)
    }

    /// Why the practice did not finish, in words the Watch screen can say.
    enum Failure: Equatable {
        /// The Practice app inside Front Desk could not be opened.
        case didNotOpen
        /// The Practice app closed before the practice ended.
        case closed
        /// The practice agent said nothing about the postcard for `Timing.practiceFirstWord`.
        case noAnswer
        /// One of the agent's `computer` commands failed with this exit status.
        case command(String, status: Int32)
        /// The underline ran out before a Stop.
        case neverStopped

        /// What went wrong, in one plain line.
        var what: String {
            switch self {
            case .didNotOpen: "The practice postcard didn’t open."
            case .closed: "The practice postcard closed before it was done."
            case .noAnswer: "The practice agent couldn’t reach the postcard."
            case .command("app", _): "The practice agent couldn’t find the postcard."
            case .command("key", _): "The practice agent couldn’t press keys on the postcard."
            case .command: "The practice agent couldn’t write on the postcard."
            case .neverStopped: "The postcard ran out of room before a Stop."
            }
        }

        /// What "Try again" does.
        var retry: String {
            switch self {
            case .neverStopped: "Try again writes a new one. Press ⌃⌘⎋ when it asks."
            default: "Try again starts over with a fresh postcard."
            }
        }

        /// For the log: no names, no text from the postcard.
        var logged: String {
            switch self {
            case .didNotOpen: "did not open"
            case .closed: "closed early"
            case .noAnswer: "no answer"
            case .command(let verb, let status): "`computer \(verb)` exited \(status)"
            case .neverStopped: "never stopped"
            }
        }
    }

    /// The keys of ⌃⌘⎋ the user is holding, so the keycaps light as they press.
    struct HeldKeys: Equatable {
        var control = false
        var command = false
        var escape = false
    }

    private(set) var stage: Stage = .starting
    private(set) var held = HeldKeys()
    /// Plain Escape was pressed: almost.
    private(set) var escapeAlone = false
    /// No Stop for a while: show how, and a button.
    private(set) var coach = false
    /// On macOS 15 and later, the first look at a window raises macOS's own screen question.
    let asksScreenQuestion = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 15

    private let stopAll: @Sendable () -> Void
    private let finished: @MainActor () -> Void
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var window: SetupWindow?
    @ObservationIgnored private var keys: Any?
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var firstWord: Task<Void, Never>?
    /// What the practice agent printed that is not a whole line yet.
    @ObservationIgnored private var pending = ""
    @ObservationIgnored private var attempts = 0

    init(stopAll: @escaping @Sendable () -> Void, finished: @escaping @MainActor () -> Void) {
        self.stopAll = stopAll
        self.finished = finished
    }

    /// Opens the postcard beside setup's window and starts the practice agent. Layout never fails
    /// the practice: the window makes room on whatever display it is on.
    func start(beside window: SetupWindow?) {
        self.window = window
        attempts += 1
        stage = .starting
        coach = false
        escapeAlone = false
        pending = ""
        let postcardFrame = window?.makeRoomForPostcard() ?? SetupWindow.postcardFrame(on: NSScreen.main)
        let practice = Process()
        practice.executableURL = Bundle.main.bundleURL
            .appending(path: "Contents/Helpers/Practice.app/Contents/MacOS/Practice")
        let firstName = NSFullUserName().split(separator: " ").first.map(String.init) ?? NSUserName()
        practice.arguments = [
            "--first-name", firstName,
            "--frame",
            [postcardFrame.minX, postcardFrame.minY, postcardFrame.width, postcardFrame.height]
                .map { String(Int($0)) }.joined(separator: ","),
        ]
        let output = Pipe()
        practice.standardOutput = output
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            let text = String(decoding: data, as: UTF8.self)
            Task { @MainActor [weak self] in self?.received(text) }
        }
        practice.terminationHandler = { [weak self] ended in
            let status = ended.terminationStatus
            Task { @MainActor [weak self] in self?.exited(ended, status: status) }
        }
        do {
            try practice.run()
        } catch {
            Log.setup.error("Could not start the practice: \(error, privacy: .public)")
            return fail(.didNotOpen)
        }
        Log.setup.notice("Practice started, attempt \(self.attempts, privacy: .public)")
        process = practice
        watchKeys()
        firstWord = Task { [weak self] in
            do {
                try await Task.sleep(for: Timing.practiceFirstWord)
            } catch {
                return
            }
            if self?.stage == .starting { self?.fail(.noAnswer) }
        }
    }

    /// "Stop" on setup's window: the same Stop as the menu's.
    func stop() {
        stopAll()
    }

    /// "Try again" after a failure.
    func retry() {
        end()
        start(beside: window)
    }

    /// Ends the practice and closes the postcard.
    func end() {
        watcher?.cancel()
        watcher = nil
        firstWord?.cancel()
        firstWord = nil
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
        // Cleared first, so the exit this causes is not taken for the practice closing by itself.
        let ending = process
        process = nil
        ending?.terminate()
    }

    /// Output arrives in pieces that need not end at a line break; only whole lines are read.
    private func received(_ text: String) {
        pending += text
        while let newline = pending.firstIndex(of: "\n") {
            heard(String(pending[..<newline]))
            pending.removeSubrange(...newline)
        }
    }

    /// The Practice app exited. Expected after a Stop or a failure; otherwise it closed early.
    private func exited(_ ended: Process, status: Int32) {
        guard ended === process else { return }
        process = nil
        switch stage {
        case .stopped, .failed: return
        default:
            Log.setup.error("The practice app exited with status \(status, privacy: .public) before it was done")
            fail(.closed)
        }
    }

    /// One line from the practice agent: what it just did.
    private func heard(_ line: String) {
        let words = line.split(separator: " ")
        switch words.first {
        case "writing":
            stage = .writing
        case "greeted":
            stage = .covered
            window?.cover()
        case "underline":
            stage = .stopPrompt
            startCoach()
        case "stopped":
            stage = .stopped
            NSSound(named: "Pop")?.play()
            let finished = finished
            watcher?.cancel()
            watcher = Task { [weak self] in
                do {
                    try await Task.sleep(for: Timing.practiceStoppedHold)
                } catch {
                    return
                }
                self?.end()
                finished()
            }
        case "failed":
            let reason = words.dropFirst()
            if reason.first == "never-stopped" {
                fail(.neverStopped)
            } else {
                let verb = reason.first.map(String.init) ?? "command"
                fail(.command(verb, status: reason.dropFirst().first.flatMap { Int32($0) } ?? -1))
            }
        default:
            return
        }
    }

    private func fail(_ failure: Failure) {
        Log.setup.error(
            "The practice failed (attempt \(self.attempts, privacy: .public)): \(failure.logged, privacy: .public)")
        end()
        stage = .failed(failure, attempts: attempts)
    }

    private func startCoach() {
        watcher?.cancel()
        watcher = Task { [weak self] in
            do {
                try await Task.sleep(for: Timing.practiceCoach)
            } catch {
                return
            }
            self?.coach = true
        }
    }

    /// The keycaps follow the keys: ⌃ and ⌘ while held, ⎋ when pressed alone (the shortcut itself
    /// never reaches the window; macOS hands it to the Stop hot key).
    private func watchKeys() {
        guard keys == nil else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .keyUp]) { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            self?.held.control = flags.contains(.control)
            self?.held.command = flags.contains(.command)
            if event.keyCode == 53 {
                self?.held.escape = event.type == .keyDown
                if event.type == .keyDown, self?.stage == .stopPrompt { self?.escapeAlone = true }
                return nil
            }
            return event
        }
    }
}

#if DEBUG
    extension PracticeRun {
        /// The practice held at one stage, for drawing the Watch screen in tests.
        static func preview(
            stage: Stage, held: HeldKeys = HeldKeys(), coach: Bool = false
        ) -> PracticeRun {
            let run = PracticeRun(stopAll: {}, finished: {})
            run.stage = stage
            run.held = held
            run.coach = coach
            return run
        }
    }
#endif
