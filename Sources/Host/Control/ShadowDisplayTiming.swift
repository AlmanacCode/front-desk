// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation

/// Timing constants for Front Desk's off-screen Shadow Display and Chromium AX hydration.
enum ShadowDisplayTiming {
    /// Wait after creating the virtual display for WindowServer to register its bounds.
    static let displaySettle: Duration = .milliseconds(400)

    /// Fast poll interval while waiting for a freshly launched hidden app's first window.
    static let fastPoll: Duration = .milliseconds(20)

    /// Poll interval while waiting for a window's AX tree to finish hydrating.
    static let pollInterval: Duration = .milliseconds(100)

    /// Maximum time to wait for a hidden app to expose its first window before unhiding fallback.
    static let hiddenWindowTimeout: Duration = .milliseconds(1500)

    /// Maximum time to wait for a newly launched app to create its first window.
    static let windowAppearTimeout: Duration = .seconds(6)

    /// Brief activation pulse while the window is already on the Shadow Display so Chromium
    /// mounts and paints its WebContents and AXWebArea.
    static let hydrationPulse: Duration = .milliseconds(250)

    /// Maximum time after the hydration pulse to wait for Chromium's AXWebArea to populate.
    static let hydrationTimeout: Duration = .milliseconds(3500)
}
