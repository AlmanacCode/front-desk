// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// How a call to the reading-and-input child can fail. The reason strings are for the log only;
/// agents see the Problem the caller makes from the case.
public enum EngineError: Error, Sendable, Equatable {
    /// It could not be started, or it failed too often to be started again yet.
    case unavailable(reason: String)
    /// An input passed its deadline before its effect could be observed.
    case timedOut
    /// The target app did not answer a read or pre-dispatch check.
    case appUnavailable
    /// The child exited while the call was in flight.
    case crashed
    /// The host ended the call: the person pressed Stop, or took the Mac back from a moment in
    /// front. The input may or may not have been sent.
    case cancelled
    /// The child cannot confirm how much of the command reached the app.
    case deliveryUnconfirmed
    /// The input was dispatched, but its effect needs an independent observation.
    case effectUnverified
    /// A button returned an error and its app opened this window during the press.
    case verifyOpenedWindow(pid: Int32, number: Int)

    public var needsObservation: Bool {
        switch self {
        case .effectUnverified, .verifyOpenedWindow: true
        default: false
        }
    }
    /// The child answered and did nothing, for this reason.
    case refused(Refusal)

    /// Why the child did not act. Each reason is decided from the child's error code, once, in the
    /// adapter.
    public enum Refusal: Sendable, Equatable {
        /// The element is not there any more.
        case elementGone
        /// A sheet attached to the element's window covers it; it works again once the sheet is gone.
        case elementCovered
        case notSettable
        /// The window closed.
        case windowGone
        /// The app quit.
        case appGone
        /// No app has that name.
        case appNotFound
        /// A menu path's item does not exist (or is disabled) right now.
        case menuUnavailable
        /// The text to select is not in the element, or is there more than once.
        case textNotFound
        case textAmbiguous(count: Int)
        case callerLeft
        case screenshotNeeded
        case outsideScreenshot(Int, Int)
        /// An Accessibility or Screen Recording switch is off.
        case screenAccessOff
        case permissionMissing
        /// The screen is locked or asleep.
        case screenLocked
        /// The host ended this agent's cursor session while the call was on its way: the user
        /// pressed Stop, or the session's apps were released. Nothing ran.
        case sessionEnded
        /// The input could not be delivered in the background, and nothing was sent; it can be with
        /// the app in front.
        case needsForeground
        /// The input could not be delivered in the background, and bringing the app forward would
        /// not help or would move the user's screen (a window on another Space).
        case notReachable
        /// The app is hidden or the window minimised: only its elements' own actions reach it.
        /// Keys, text and pointer input would have to show it first, which changes the user's
        /// screen, so they are refused.
        case notShown
        /// Anything else; `code` is for the log.
        case other(code: String)

        /// A short code for the reason, for a problem's context.
        public var code: String {
            switch self {
            case .other(let code): code
            case .textAmbiguous: "text_ambiguous"
            default: String(describing: self)
            }
        }
    }

    public var problem: Problem {
        switch self {
        case .unavailable:
            Problem(
                .computerNotRunning,
                detail: "Front Desk could not start reading apps, so nothing ran. "
                    + "Run `computer doctor` and tell the user what it says.")
        case .appUnavailable:
            Problem(
                .appNotResponding,
                detail: "The app did not answer, so this step could not finish. Run `computer state` when it responds.",
                category: .unavailable)
        case .timedOut, .crashed, .cancelled:
            Problem(
                .outcomeUnknown,
                detail: "Front Desk stopped responding during the command, so it may or may not "
                    + "have run. Check the app before you repeat it.",
                effect: .unknown)
        case .deliveryUnconfirmed, .effectUnverified, .verifyOpenedWindow:
            Problem(
                .outcomeUnknown,
                detail: "Front Desk could not confirm what happened. Check the app before you repeat the command.",
                effect: .unknown)
        case .refused(.outsideScreenshot(let width, let height)):
            Problem(
                .invalidCommand,
                detail: "A point is outside the \(width) × \(height) screenshot. "
                    + "Use x from 0 up to \(width) and y from 0 up to \(height), excluding the upper bounds.")
        case .refused(.callerLeft):
            CallError.callerLeft.problem
        case .refused(.screenshotNeeded):
            Problem(
                .invalidCommand,
                detail: "This window needs a current screenshot before it can take pixel input. "
                    + "Run `computer screenshot` or `app.screenshot()`, then use coordinates from that image.")
        case .refused(.screenAccessOff):
            .screenAccessOff
        case .refused(.permissionMissing):
            Problem(
                .permissionMissing,
                detail: "Front Desk can no longer see app windows because one of its switches was turned off, so "
                    + "nothing ran. Ask the user to open Front Desk from the menu bar and turn it back on, then "
                    + "run the command again.")
        case .refused(.screenLocked):
            SessionError.screenUnavailable(.locked).problem
        case .refused(let refusal):
            Problem(
                .internalError,
                detail: "Front Desk could not do that in the app, so nothing ran. "
                    + "Run `computer state` and try another way.",
                category: .unavailable,
                // The reason's code, which the host's log may not keep (macOS drops a process's log
                // lines while it logs too much): a code, never app text.
                context: ["reason": .string(refusal.code)])
        }
    }
}
