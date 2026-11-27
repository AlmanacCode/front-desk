// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Testing

@testable import Host

/// The guide card sits by System Settings and never on it.
@MainActor
struct GuideCardTests {
    private let screen = NSRect(x: 0, y: 0, width: 1512, height: 944)

    private func card(at origin: NSPoint) -> NSRect { NSRect(origin: origin, size: GuideCard.size) }

    @Test func itSitsUnderTheWindowWhenThereIsRoom() {
        let settings = NSRect(x: 300, y: 400, width: 715, height: 500)
        let placed = card(at: GuideCard.place(beside: settings, near: nil, within: screen))
        #expect(placed.maxY < settings.minY)
        #expect(!placed.intersects(settings))
    }

    @Test func itLinesUpWithTheRingedRow() {
        let settings = NSRect(x: 300, y: 400, width: 715, height: 500)
        let row = NSRect(x: 540, y: 600, width: 447, height: 40)
        let placed = card(at: GuideCard.place(beside: settings, near: row, within: screen))
        #expect(abs(placed.midX - row.midX) < 1)
    }

    @Test func aTallWindowPutsItBesideTheWindowLevelWithTheRow() {
        let settings = NSRect(x: 284, y: 60, width: 715, height: 860)
        let row = NSRect(x: 526, y: 420, width: 447, height: 40)
        let placed = card(at: GuideCard.place(beside: settings, near: row, within: screen))
        #expect(!placed.intersects(settings))
        #expect(placed.minX >= settings.maxX)
        #expect(abs(placed.midY - row.midY) < 1)
    }

    @Test func onlyTheExpectedPaneAndUniqueVisibleRowCanBeRinged() {
        let row = NSRect(x: 500, y: 500, width: 420, height: 40)
        #expect(SettingsRowFinder.isExpectedPane("Accessibility", permission: .accessibility))
        #expect(!SettingsRowFinder.isExpectedPane("Screen Recording", permission: .accessibility))
        #expect(!SettingsRowFinder.isExpectedPane("Enregistrement de l’écran", permission: .screenRecording))
        #expect(!SettingsRowFinder.isExpectedPane(nil, permission: .accessibility))
        #expect(SettingsRowFinder.unambiguousRow(matches: 1, visible: [row]) == .row(row))
        #expect(SettingsRowFinder.unambiguousRow(matches: 1, visible: []) == nil)
        #expect(SettingsRowFinder.unambiguousRow(matches: 2, visible: [row]) == nil)
    }

    @Test func noRoomOnTheRightMeansTheLeft() {
        let settings = NSRect(x: 700, y: 60, width: 715, height: 860)
        let placed = card(at: GuideCard.place(beside: settings, near: nil, within: screen))
        #expect(placed.maxX <= settings.minX)
    }
}
