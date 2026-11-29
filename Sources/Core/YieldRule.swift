// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// The user's last input in one app, as the host's activity watcher recorded it.
public struct UserInput: Sendable, Equatable {
    public let at: ContinuousClock.Instant
    /// A key press, rather than a click or a scroll; it only changes the words agents read.
    public let typing: Bool

    /// A hardware timestamp has no receiving app.
    public let appKnown: Bool
    /// The receiving window number, when the system reported one and its owner matched.
    public let window: Int?

    public init(at: ContinuousClock.Instant, typing: Bool, appKnown: Bool = true, window: Int? = nil) {
        self.at = at
        self.typing = typing
        self.appKnown = appKnown
        self.window = window
    }
}

/// Decides whether an agent's action may run in an app the user may be using. The user always
/// wins: while they are active in the app the action waits until they have been quiet for
/// `quiet`, at most `cap` from the start of the wait, and then gives up with `user_acting`. Once
/// they are quiet, an action on an app the user touched since the agent's last output first looks
/// at the window (`look`): it still runs when nothing it depends on changed (`ChangeCheck`). Input
/// after that look means the user came back while the call was acting, so the action does not
/// run: `app_changed`. Pure, so the timing is tested with chosen instants instead of a clock.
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
        /// The user used the app after the agent's picture of it: look before acting.
        case look(UserInput)
        case refuse(SessionError)
    }

    /// - Parameters:
    ///   - lastInput: the user's last input in the app, if any was seen.
    ///   - lastOutput: when the session last printed this app's state; nil before it ever has.
    ///   - looked: when this call last looked at the app before acting, if it has.
    ///   - waitStarted: when this action began waiting.
    public func decide(
        app: String,
        lastInput: UserInput?,
        lastOutput: ContinuousClock.Instant?,
        looked: ContinuousClock.Instant? = nil,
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
        if let looked {
            return lastInput.at > looked ? .refuse(.appChanged(app: app, why: .byPerson)) : .act
        }
        if let lastOutput, lastInput.at > lastOutput { return .look(lastInput) }
        return .act
    }
}
