// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// The user's last input in one app, as the host's activity watcher recorded it.
public struct UserInput: Sendable, Equatable {
    public let at: ContinuousClock.Instant
    /// A key press, rather than a click or a scroll; it only changes the words agents read.
    public let typing: Bool

    /// A hardware timestamp has no receiving app.
    public let appKnown: Bool

    public init(at: ContinuousClock.Instant, typing: Bool, appKnown: Bool = true) {
        self.at = at
        self.typing = typing
        self.appKnown = appKnown
    }
}

/// Decides whether an agent's action may run in an app the user may be using. The user always
/// wins: while they are active in the app the action waits until they have been quiet for
/// `quiet`, at most `cap` from the start of the wait, and then gives up with `user_acting`. Once
/// they are quiet, an action whose app the user touched since the agent's last output does not
/// run either, because the agent decided it on a picture that is no longer true: `app_changed`.
/// Pure, so the timing is tested with chosen instants instead of a clock.
public struct YieldRule: Sendable {
    public let quiet: Duration
    public let cap: Duration

    public init(quiet: Duration = Timing.userQuiet, cap: Duration) {
        self.quiet = quiet
        self.cap = cap
    }

    public enum Decision: Sendable, Equatable {
        case act
        /// Ask again at this instant, or sooner when new input arrives.
        case waitUntil(ContinuousClock.Instant)
        case refuse(SessionError)
    }

    /// - Parameters:
    ///   - lastInput: the user's last input in the app, if any was seen.
    ///   - lastOutput: when the session last printed this app's state; nil before it ever has.
    ///   - waitStarted: when this action began waiting.
    public func decide(
        app: String,
        lastInput: UserInput?,
        lastOutput: ContinuousClock.Instant?,
        waitStarted: ContinuousClock.Instant,
        now: ContinuousClock.Instant
    ) -> Decision {
        guard let lastInput else { return .act }
        let quietAt = lastInput.at + quiet
        if now < quietAt {
            let giveUpAt = waitStarted + cap
            guard now < giveUpAt else {
                return .refuse(.userActing(app: app, typing: lastInput.typing, appKnown: lastInput.appKnown))
            }
            return .waitUntil(min(quietAt, giveUpAt))
        }
        if let lastOutput, lastInput.at > lastOutput {
            return .refuse(.appChanged(app: app, byUser: lastInput.appKnown))
        }
        return .act
    }
}
