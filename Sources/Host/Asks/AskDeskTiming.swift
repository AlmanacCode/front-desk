// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core

/// The person's side of the ask loop, beside the rest of the host's durations in `Timing`.
extension Timing {
    /// 2 s: after a step in the person's hands is done, how long the tile says "back to your app"
    /// (with Stay) before their app comes back. Long enough to read and choose Stay; short enough
    /// that they are not left in the agent's window.
    static let askHandBack: Duration = .seconds(2)

    /// 15 s: an ask nobody answered this long becomes a macOS notification, when the person turned
    /// those on. Long enough to finish a sentence and glance at the tile; short enough that an ask
    /// is not lost while they look elsewhere.
    static let askUnseen: Duration = .seconds(15)

    /// 1 s: how often a waiting ask is looked at for that.
    static let askNoticeLook: Duration = .seconds(1)
}
