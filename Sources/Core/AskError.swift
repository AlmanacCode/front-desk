// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// How a call that needs the person ends while they have not finished. Each case is one Problem
/// type; every detail names the ask and the one next step.
public enum AskError: Error, Sendable, Equatable {
    /// Front Desk asked the person just now, because the command needs them; nothing ran.
    case asked(Ask, because: Need)
    /// The ask is still open: not answered yet, or in the person's hands.
    case stillWaiting(Ask, waited: Duration)
    case declined(Ask)
    case expired(Ask)
    /// The session has no such ask (Front Desk restarted, or it was resolved long ago).
    case unknown(id: String?)
    /// Another agent's ask holds the window: the person may be typing a password in it.
    case held(Ask)

    /// What made Front Desk ask on its own.
    public enum Need: Sendable, Equatable {
        /// The input works only with its app in front. `line` is the batch line.
        case front(line: Int?)
        /// macOS may show a first-open approval prompt for this app.
        case firstOpen(line: Int?)
        /// The command would write text into a password field.
        case secureField(id: ElementID, line: Int?)
        /// The agent asked with `computer ask`.
        case agent
        /// The person is using the window the agent holds.
        case yourWindow(line: Int?)
    }

    public var problem: Problem { problem(presence: .here) }

    /// The Problem, saying so when the person is away: then the agent should not wait on the ask.
    public func problem(presence: Presence) -> Problem {
        switch self {
        case .asked(let ask, let need):
            let lead: String
            switch need {
            case .front(let line):
                lead =
                    "This needs \(ask.app.name) in front, so \(Self.what(line)) did not run. \(Product.name) asked the "
                    + "person to do this step (ask \(ask.id))."
            case .firstOpen(let line):
                lead =
                    "macOS may ask for approval, so \(Self.what(line)) did not open \(ask.app.name). "
                    + "\(Product.name) asked the person to open it once (ask \(ask.id))."
            case .secureField(let id, let line):
                lead =
                    "Element \(id) is a password field, which you never type into, so \(Self.what(line)) did not run. "
                    + "\(Product.name) asked the person to sign in to \(ask.app.name) (ask \(ask.id))."
            case .agent:
                lead = "\(Product.name) asked the person (ask \(ask.id)); nothing ran yet."
            case .yourWindow(let line):
                let window = ask.window.map { "“\(ElementText.clean($0.title))”" } ?? "your window"
                lead =
                    "The person is using \(window) in \(ask.app.name), the window you hold, so \(Self.what(line)) "
                    + "did not run. \(Product.name) asked them whether you may carry on (ask \(ask.id))."
            }
            let next =
                (ask.isPersonsTurn ? nil : presence.sentence(ask: ask.id))
                ?? "Run `computer wait \(ask.id)`; it returns when they are done. Keep your turn open."
            return Problem(
                .waitingForPerson, detail: lead + " " + next,
                context: Self.context(ask, waited: .zero).merging(presence.context) { $1 })
        case .stillWaiting(let ask, let waited):
            let state = ask.isPersonsTurn ? "The person is on it" : "Still waiting for the person"
            let away = ask.isPersonsTurn ? nil : presence.sentence(ask: ask.id)
            return Problem(
                .waitingForPerson,
                detail: "\(state) (ask \(ask.id), \(Self.seconds(waited)) s). "
                    + (away ?? "Run `computer wait \(ask.id)` again; don't end your turn."),
                context: Self.context(ask, waited: waited).merging(presence.context) { $1 })
        case .declined(let ask) where ask.reason == .yourWindow:
            let window = ask.window.map { "“\(ElementText.clean($0.title))”" } ?? "the window"
            return Problem(
                .declinedByPerson,
                detail: "The person kept \(window) in \(ask.app.name) (ask \(ask.id)), so your hold on it ended and "
                    + "nothing ran. Open your own window (`computer menu File > New Window`) or work elsewhere.",
                context: Self.context(ask, waited: nil))
        case .declined(let ask):
            return Problem(
                .declinedByPerson,
                detail: "The person chose Not now (ask \(ask.id)), so nothing ran. Do the task another way, or ask "
                    + "them in your chat.",
                context: Self.context(ask, waited: nil))
        case .expired(let ask):
            if case .expired(.stopped) = ask.phase { return SessionError.stopped.problem }
            let why =
                if case .expired(.abandoned) = ask.phase {
                    "The ask (\(ask.id)) was withdrawn: nothing waited on it for \(Self.seconds(Timing.askAbandoned) / 60) minutes."
                } else {
                    "Nobody answered the ask (\(ask.id)) within an hour."
                }
            return Problem(
                .askExpired,
                detail: why + " Run your command again to ask again, or tell your user what you need.",
                context: Self.context(ask, waited: nil))
        case .unknown(let id):
            let name = id.map { " (\($0))" } ?? String()
            return Problem(
                .askExpired,
                detail:
                    "You have no open ask\(name): \(Product.name) may have restarted. Run your command again; it asks "
                    + "the person again if it still needs them.")
        case .held(let ask):
            let title = ask.window.map { " “\(ElementText.clean($0.title))”" } ?? String()
            return Problem(
                .userActing,
                detail:
                    "The person is signing in in\(title) in \(ask.app.name), so \(Product.name) holds every read of "
                    + "that window until they are done. Work in another window, or run it again in a minute.")
        }
    }

    private static func context(_ ask: Ask, waited: Duration?) -> [String: JSONValue] {
        var context: [String: JSONValue] = ["ask": .string(ask.id), "reason": .string(ask.reason.rawValue)]
        if let waited { context["waited_s"] = .number(Double(seconds(waited))) }
        if let bundleID = ask.app.bundleID { context["bundle_id"] = .string(bundleID) }
        return context
    }

    static func seconds(_ duration: Duration) -> Int {
        Int(duration.components.seconds)
    }

    private static func what(_ line: Int?) -> String {
        line.map { "line \($0)" } ?? "your command"
    }
}
