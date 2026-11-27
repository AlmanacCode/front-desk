// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// An input that left the person's keyboard somewhere they did not put it, or met the person's own
/// typing. Never a success: what the input did is unknown unless nothing was sent.
public enum KeyboardError: Error, Sendable, Equatable {
    /// The input moved the keyboard into `app` (or a panel of it) and Front Desk gave it back,
    /// or could not (`returned` false). `sent` is whether the input may have reached the app.
    case taken(app: String, returned: Bool, sent: Bool)
    /// The person's key press reached `app` during the input, so Front Desk gave them their
    /// keyboard back at once.
    case personActed(app: String)

    public var problem: Problem {
        switch self {
        case .taken(let app, let returned, let sent):
            Problem(
                .keyboardReturned,
                detail: "\(app) took the user's keyboard during your command, so "
                    + (returned
                        ? "Front Desk gave it back to the user. "
                        : "Front Desk tried to give it back and asked the user to click their own window. ")
                    + (sent
                        ? "The command may or may not have run. Run `computer state` and check before you repeat it."
                        : "The command did not run. Keys and text to this window take the user's keyboard, so "
                            + "Front Desk will not send them: use element IDs (click, set, select), or ask the user "
                            + "to do this step."),
                effect: sent ? .unknown : .none)
        case .personActed(let app):
            Problem(
                .userActing,
                detail: "The user's typing reached \(app) during your command, so Front Desk gave them their "
                    + "keyboard back. The command may or may not have run. Run `computer state` and check before "
                    + "you repeat it, and don't end your turn.",
                effect: .unknown)
        }
    }
}
