// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Testing

@testable import Host

/// The menu bar item counts as seen only where the user can see it: visible to macOS, on a
/// display, and beside the notch, never under it.
struct MenuBarSightTests {
    /// A 1512 × 982 built-in display with a notch from 655 to 857.
    private let notched = MenuBarSight.Screen(
        frame: NSRect(x: 0, y: 0, width: 1_512, height: 982),
        left: NSRect(x: 0, y: 945, width: 655, height: 37), right: NSRect(x: 857, y: 945, width: 655, height: 37))
    private let plain = MenuBarSight.Screen(
        frame: NSRect(x: -1_151, y: 982, width: 1_920, height: 1_080), left: nil, right: nil)

    @Test func besideTheNotchIsSeen() {
        #expect(MenuBarSight.isSeen(NSRect(x: 1_100, y: 945, width: 35, height: 37), visible: true, screens: [notched]))
    }

    @Test func underTheNotchIsNotSeen() {
        // Where a full menu bar leaves an overflowing item: behind the notch.
        #expect(!MenuBarSight.isSeen(NSRect(x: 700, y: 945, width: 35, height: 37), visible: true, screens: [notched]))
    }

    @Test func notVisibleOrOffEveryDisplayIsNotSeen() {
        #expect(
            !MenuBarSight.isSeen(NSRect(x: 1_100, y: 945, width: 35, height: 37), visible: false, screens: [notched]))
        #expect(
            !MenuBarSight.isSeen(NSRect(x: 5_000, y: 945, width: 35, height: 37), visible: true, screens: [notched]))
        #expect(!MenuBarSight.isSeen(.zero, visible: true, screens: [notched]))
    }

    @Test func onADisplayWithoutANotchVisibleIsSeen() {
        #expect(
            MenuBarSight.isSeen(
                NSRect(x: 600, y: 2_038, width: 35, height: 24), visible: true, screens: [notched, plain]))
    }
}
