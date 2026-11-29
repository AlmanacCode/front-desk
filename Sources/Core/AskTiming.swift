// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// The ask loop's durations, beside the rest in `Timing`.
extension Timing {
    /// 60 min: an ask nobody answered is withdrawn after this, and the agent hears `ask_expired`.
    /// Long enough for a person in a meeting; an agent still waiting after an hour should say so in
    /// its chat instead.
    public static let askLifetime: Duration = .seconds(3_600)

    /// 2 min: an ask whose agent stopped running `computer wait` for this long, before the person
    /// started on it, is withdrawn. Agents re-run a wait within seconds; one that went quiet this
    /// long ended its turn, and a tile asking for it would ask for nothing.
    public static let askAbandoned: Duration = .seconds(120)

    /// 10 min: how long a resolved ask is kept for its agent's next `wait` to hear how it ended.
    public static let askKept: Duration = .seconds(600)

    /// 0.5 s: how often a waiting agent's call looks at its ask. Done is seen within half a
    /// second, and each look reads only the window server and the activity tap.
    public static let askPoll: Duration = .milliseconds(500)

    /// 2 s: Front Desk reads a window to see whether the named element has gone only once the
    /// person has been quiet in it this long, never while they type in it.
    public static let askQuietBeforeLook: Duration = .seconds(2)

    /// 2 s between those reads: a sign-in page changes once, not continuously.
    public static let askLookEvery: Duration = .seconds(2)

    /// 10 s between those reads before the person pressed the ask's button: they may do the step
    /// without it, but an hour of unanswered ask must not read a busy window 1,800 times.
    public static let askLookWhileWaiting: Duration = .seconds(10)

    /// 3 s: the person used the window during their turn, then went to another app for this long:
    /// they are done with it.
    public static let askLeftFor: Duration = .seconds(3)
}
