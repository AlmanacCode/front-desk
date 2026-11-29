// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// Why a session's call did not run. Each case is one Problem type; the details are the exact
/// sentences agents are taught to act on.
public enum SessionError: Error, Sendable, Equatable {
    /// The user pressed Stop (or Stop all, or ⌃⌘⎋) for this agent.
    case stopped
    /// The user pressed Stop just as the agent's command finished: it ran, and the state after it
    /// was not read.
    case stoppedAfterRunning
    /// The user kept using the app for the whole wait.
    case userActing(app: String, typing: Bool, appKnown: Bool = true)
    /// The app changed after the agent's last output in a way the input depends on (`why`).
    case appChanged(app: String, why: AppChange)
    /// Another session holds the app; `holder` is that session's agent.
    case appInUse(app: String, holder: String)
    /// The user keeps agents out of the app, or it is one agents are always kept out of.
    case appProtected(app: String)
    /// The screen is locked or another user is on it.
    case screenUnavailable(ScreenState)

    public var problem: Problem {
        switch self {
        case .stopped:
            Problem(
                .userStopped,
                detail: "The user stopped you, so your command did not run. Stop, tell them what you finished, "
                    + "and say you can continue when they ask.")
        case .stoppedAfterRunning:
            Problem(
                .userStopped,
                detail: "The user stopped you just after your command ran. Stop, tell them what you finished, "
                    + "and say you can continue when they ask.", effect: .applied)
        case .userActing(let app, let typing, let appKnown):
            Problem(
                .userActing,
                detail: "The user is \(Self.activity(in: app, typing: typing, appKnown: appKnown)), "
                    + "so your command did not run. Run it again, and don't end your turn.")
        case .appChanged(let app, let why):
            Problem(.appChanged, detail: Self.changed(app, why), context: Self.context(why))
        case .appInUse(let app, let holder):
            Problem(
                .appInUse,
                detail: "Another agent (\(holder)) is using \(app), so your command did not run. "
                    + "Work in another app, or run it again in a minute.")
        case .appProtected(let app):
            Problem(
                .appProtected,
                detail: "Agents are not allowed to use \(app), so nothing ran. Do the task another way, or ask the "
                    + "user to do this step.")
        case .screenUnavailable(let screen):
            Problem(
                .screenLocked,
                detail: screen == .otherUser
                    ? "Another user is using this Mac's screen, so nothing ran. Ask the user to switch back to "
                        + "their account, then try again."
                    : "The Mac is locked, so nothing ran. Ask the user to unlock it, then try again.")
        }
    }

    /// What changed, that nothing was sent, and the one next step.
    private static func changed(_ app: String, _ why: AppChange) -> String {
        let notRun = "so your command did not run"
        let decide = "The current state is below; decide your next step from it."
        switch why {
        case .unseen:
            return "\(app) may have changed since your last output, \(notRun). \(decide)"
        case .byPerson:
            return "The user changed \(app) since your last output, \(notRun). \(decide)"
        case .navigated(let byPerson):
            let who = byPerson ? "The user opened" : "\(app) went to"
            return "\(who) another page or document in \(app) since your last output, \(notRun). \(decide)"
        case .windowMoved:
            return "The \(app) window moved since your last output, so a point from your last screenshot would land "
                + "somewhere else and nothing was sent. Use an element ID, or take a new screenshot."
        case .pointStale:
            return "The user changed \(app) since your last output, so a point from your last screenshot may land on "
                + "something else and nothing was sent. Use an element ID, or take a new screenshot."
        case .element(let id):
            return "The user changed element \(id) in \(app) since your last output, \(notRun). The current state is "
                + "below; check that \(id) is still what you want."
        case .draft(let id):
            return "The user typed in element \(id) in \(app) since your last output, \(notRun) and their text is "
                + "kept. The current state is below; ask them before you change it."
        case .focusMoved(let byPerson):
            let who = byPerson ? "The user moved the keyboard focus" : "The keyboard focus moved"
            return "\(who) in \(app) since your last output, so your keys or text were not sent. The current state "
                + "is below; click the field you mean first."
        }
    }

    /// The element a refusal names, and why, for code that reads it.
    private static func context(_ why: AppChange) -> [String: JSONValue] {
        switch why {
        case .unseen: ["reason": .string("unseen")]
        case .byPerson: ["reason": .string("user")]
        case .navigated: ["reason": .string("navigated")]
        case .windowMoved: ["reason": .string("window_moved")]
        case .pointStale: ["reason": .string("point_stale")]
        case .element(let id): ["reason": .string("element"), "element": .number(Double(id.rawValue))]
        case .draft(let id): ["reason": .string("draft"), "element": .number(Double(id.rawValue))]
        case .focusMoved: ["reason": .string("focus_moved")]
        }
    }

    private static func activity(in app: String, typing: Bool, appKnown: Bool) -> String {
        if appKnown { return typing ? "typing in \(app)" : "using \(app)" }
        return typing ? "typing" : "using the Mac"
    }
}

/// Why typing cannot be sent.
public enum InputError: Error, Sendable, Equatable {
    /// Secure keyboard entry is on. macOS hides the user's key events. Front Desk leaves
    /// text entry to the user, including writes through Accessibility.
    case blocked(holder: String?, line: Int?)
    /// The person types through an input method, which would turn the agent's keys into its own
    /// text, and the field takes no exact insert.
    case inputMethod(name: String, line: Int?)

    public var problem: Problem {
        switch self {
        case .inputMethod(let name, let line):
            let command = line.map { "Line \($0)" } ?? "Your command"
            return Problem(
                .inputBlocked,
                detail: "The Mac types through \(name), which turns key presses into its own text, and this field "
                    + "takes no exact insert, so \(command.lowercased()) typed nothing. Write the field with set, or "
                    + "ask the user to type it.")
        case .blocked(let holder, let line):
            let owner = holder.map { " (macOS reports \($0))" } ?? String()
            let command = line.map { "Line \($0)" } ?? "Your command"
            return Problem(
                .inputBlocked,
                detail: "Secure input is on\(owner). \(command) sent no keys or text. "
                    + "Reading, clicks, and non-text element actions are available. Ask the user to enter the text or keys."
            )
        }
    }
}
