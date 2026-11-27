// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core

/// Setup's waits, each with its reason.
extension Timing {
    /// 0.25 s: the guide card follows the System Settings window at this rate, so it keeps up when
    /// the window is dragged without costing anything noticeable.
    static let setupTick: Duration = .milliseconds(250)

    /// 1 s: how often setup reads the switches. A switch applies at once, so a second's delay is
    /// the most the user waits to see its stamp.
    static let setupFacts: Duration = .seconds(1)

    /// 1.5 s: how long macOS gets to show its own prompt after a request before setup opens the
    /// pane itself. macOS shows each prompt only once per app, so silence means it will not come.
    static let setupPromptGrace: Duration = .milliseconds(1_500)

    /// 1.4 s: a stamp stays in view this long before the next step opens by itself.
    static let setupStampHold: Duration = .milliseconds(1_400)

    /// 5 s: a setup step started by setup itself (a relaunch, the next screen) takes the keyboard
    /// only after the user has typed, clicked and scrolled nowhere for this long. Typing pauses
    /// between words and sentences are well under it, so a window never catches the next word.
    static let setupIdleBeforeFocus: Duration = .seconds(5)

    /// 3 s: the next switch's announcement stays up this long before setup asks macOS for it, so
    /// the user reads what macOS is about to say before it says it.
    static let setupAnnounce: Duration = .seconds(3)

    /// 20 s: with no switch change for this long, the guide card adds how to find the right row.
    static let setupStuck: Duration = .seconds(20)

    /// 2 s: System Settings closed for this long counts as the user leaving it, not as a pane
    /// change (which briefly has no window).
    static let setupSettingsGone: Duration = .seconds(2)

    /// 30 s: the practice agent must reach the postcard by then. Its first command may start
    /// reading apps from cold (up to 10 s) and wait for the user to pause in the postcard; three
    /// times that is plenty, and much longer would leave the user looking at nothing.
    static let practiceFirstWord: Duration = .seconds(30)

    /// 8 s: with no Stop by then, the practice shows how to press it and offers a button.
    static let practiceCoach: Duration = .seconds(8)

    /// 1.6 s: the "Stopped" stamp stays before the last screen opens.
    static let practiceStoppedHold: Duration = .milliseconds(1_600)

    /// 0.8 s: "Settling in…" shows at least this long before the app copies itself into
    /// Applications and reopens, so the line is read rather than flashed.
    static let settlingIn: Duration = .milliseconds(800)

    /// 4 s: the ring stays around the menu bar item this long after the tag lands there: long
    /// enough to look up and find it, short enough not to linger.
    static let menuBarRing: Duration = .seconds(4)

    /// 2 s: while the last screen shows, how often it looks whether the menu bar item can be
    /// seen, so making room for it is noticed within a moment.
    static let menuBarLook: Duration = .seconds(2)

    /// 1 h: after "Not now", agents hear `setup_declined` this long before their request shows the
    /// first-contact card again. Often enough that a user who changes their mind is asked again,
    /// rarely enough that a busy agent does not nag.
    static let setupDeclinedQuiet: Duration = .seconds(3_600)

    /// 0.25 s, then 0.38 s each: the agents' tags drop in one by one, quick enough to read as one
    /// printing, slow enough to see each.
    static let firstTag: Duration = .milliseconds(250)
    static let nextTag: Duration = .milliseconds(380)

    /// 0.7 s: the tags finish swinging before their "Ready" stamps land.
    static let tagsSettle: Duration = .milliseconds(700)
}
