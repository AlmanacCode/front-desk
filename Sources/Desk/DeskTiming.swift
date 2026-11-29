// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// How long the holder waits for macOS, and how often it looks.
enum DeskTiming {
    /// Between looks while the new display comes up and while it is held.
    static let poll: Duration = .milliseconds(20)
    /// A new display appears in about 0.8 s; past this, macOS did not make it.
    static let appear: Duration = .seconds(5)
    /// macOS reconfigures every display after one is added or moved; the arrangement is read after.
    static let settle: Duration = .milliseconds(700)
    /// While held, the person's arrangement is checked this often.
    static let watch: Duration = .milliseconds(250)

    static func milliseconds(_ duration: Duration) -> Int { Int((duration / .milliseconds(1)).rounded()) }
}
