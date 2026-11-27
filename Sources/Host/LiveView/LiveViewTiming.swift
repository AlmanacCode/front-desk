// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core

/// The live view's durations, beside the rest of the host's in `Timing`.
extension Timing {
    /// 8 s of quiet retires a tile while the session still holds the app.
    static let liveViewQuiet: Duration = .seconds(8)

    /// 0.25 s: how often the live view looks at which agent windows the user can see. One look is a
    /// window list from the window server (about a millisecond); a quarter second lets a tile follow
    /// the user covering a window without feeling late.
    static let liveViewLook: Duration = .milliseconds(250)

    /// 0.5 s: a window must stay hidden, or in sight, this long before its tile comes or goes. An
    /// app brought forward for one input, or a window dragged across another, never flashes a tile.
    static let liveViewDwell: Duration = .milliseconds(500)

    /// 0.1 s between pictures of the front tile: 10 a second, enough to follow typing and clicks
    /// in a 220 pt picture at a fraction of the cost of the display's own rate.
    static let liveViewFrontFrame: Duration = .milliseconds(100)

    /// 0.5 s between pictures of a tile behind the front one: two a second shows it is alive; the
    /// user is not reading it.
    static let liveViewBackFrame: Duration = .milliseconds(500)

    /// 0.3 s: a tile's scale spring when it comes or goes. Calm, and over before the eye follows it.
    static let liveViewAppear: Duration = .milliseconds(300)

    /// 0.2 s: a tile's fade in or out, and the hover strip's.
    static let liveViewFade: Duration = .milliseconds(200)

    /// 0.6 s after an agent finished: the check comes in over the app's icon, once the dimmed
    /// picture has said "this is over".
    static let liveViewCheck: Duration = .milliseconds(600)

    /// 4 s: a finished agent's tile shows its check this long, then fades.
    static let liveViewDone: Duration = .seconds(4)

    /// 1.5 s: a stopped agent's tile says "Stopped" this long, as its name tag does.
    static let liveViewStopped: Duration = .milliseconds(1_500)
}
