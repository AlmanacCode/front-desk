// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// Where the user is in setup: the screen, why it is up, and how far the current switch has come.
extension Setup {
    enum Screen: Equatable {
        case move
        case hello
        case trip
        case watch
        case browser
        case ready
        /// A switch turned off later is back on.
        case fixed
    }

    enum Mode: String {
        /// The user opened the app for the first time.
        case firstRun
        /// An agent asked before setup was done: no Hello and no practice; the agent's own run is it.
        case forAgent
        /// A switch was turned off after setup.
        case fix
    }

    /// Where the trip is, for the switch it is on.
    enum Phase: Equatable {
        /// Setup explains the current switch and waits for a deliberate action.
        case announce(at: ContinuousClock.Instant?)
        /// Setup asked macOS and waits to see whether its prompt appears.
        case asking(since: ContinuousClock.Instant)
        /// macOS's own prompt is on screen.
        case prompt
        /// A prompt that went away leaves the manual Settings route available.
        case promptGone(at: ContinuousClock.Instant)
        /// The pane is open; the guide card sits under it.
        case settings(since: ContinuousClock.Instant)
        /// System Settings was closed before the switch was on.
        case away
        /// The switch is on and its stamp is landing.
        case stamped(at: ContinuousClock.Instant)
    }
}
