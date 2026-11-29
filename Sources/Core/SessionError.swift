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
    /// The app may differ from the agent's last output: the user used it since (`byUser`), or the
    /// session's apps were released since.
    case appChanged(app: String, byUser: Bool)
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
        case .appChanged(let app, let byUser):
            Problem(
                .appChanged,
                detail: (byUser ? "The user changed \(app)" : "\(app) may have changed")
                    + " since your last output, so your command did not run. The current state is below; "
                    + "decide your next step from it.")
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

    public var problem: Problem {
        switch self {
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
