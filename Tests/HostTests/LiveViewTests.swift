// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import CoreGraphics
import Testing

@testable import Host

/// The live view's rules that need no screen: when a window counts as out of sight, where tiles
/// stand, and how they move.
@MainActor
struct LiveViewTests {
    @Test func browserTileFocusRequiresAClick() {
        var press = BrowserLiveDeck.Press()
        let orphan = press.clicked(at: .zero)
        #expect(!orphan)
        press.down(.zero)
        press.dragged(CGPoint(x: 5, y: 0))
        let returnedDrag = press.clicked(at: .zero)
        #expect(!returnedDrag)
        press.down(.zero)
        let distantRelease = press.clicked(at: CGPoint(x: 0, y: 5))
        #expect(!distantRelease)
        press.down(.zero)
        let click = press.clicked(at: CGPoint(x: 1, y: 1))
        #expect(click)
        let secondRelease = press.clicked(at: .zero)
        #expect(!secondRelease)
    }

    private let display = CGRect(x: 0, y: 0, width: 1_000, height: 800)

    private func window(_ number: Int, _ bounds: CGRect, pid: Int32 = 1, layer: Int = 0) -> ListedWindow {
        ListedWindow(number: number, pid: pid, layer: layer, bounds: bounds, alpha: 1)
    }

    private func sight(_ list: [ListedWindow], ownSize: CGSize? = nil, ignoring: Set<Int32> = []) -> WindowSight {
        WindowSight.of(7, ownSize: ownSize, onScreen: list, exists: true, displays: [display], ignoring: ignoring)
    }

    @Test func aWindowWithNothingOverItIsInSight() {
        #expect(sight([window(7, CGRect(x: 100, y: 100, width: 400, height: 300))]) == .inSight)
    }

    @Test func aWindowMostlyCoveredIsHidden() {
        let target = CGRect(x: 100, y: 100, width: 400, height: 300)
        let cover = window(2, CGRect(x: 50, y: 50, width: 400, height: 400), pid: 2)
        #expect(sight([cover, window(7, target)]) == .covered)
        // A window behind it hides nothing.
        #expect(sight([window(7, target), cover]) == .inSight)
    }

    @Test func aWindowHalfCoveredIsStillSeen() {
        let target = CGRect(x: 0, y: 0, width: 400, height: 300)
        let leftThird = window(2, CGRect(x: 0, y: 0, width: 130, height: 300), pid: 2)
        #expect(sight([leftThird, window(7, target)]) == .inSight)
    }

    @Test func ourOwnWindowsAndOverlaysAboveOrdinaryWindowsHideNothing() {
        let target = CGRect(x: 100, y: 100, width: 400, height: 300)
        let whole = CGRect(x: 0, y: 0, width: 1_000, height: 800)
        // An assistant's clear overlay the size of the display, and the menu bar's level.
        let overlay = window(3, whole, pid: 5, layer: 3)
        let menuBar = window(4, whole, pid: 6, layer: 25)
        #expect(sight([overlay, menuBar, window(7, target)]) == .inSight)
        let ours = window(8, whole, pid: 99)
        #expect(sight([ours, window(7, target)], ignoring: [99]) == .inSight)
        #expect(sight([ours, window(7, target)]) == .covered)
    }

    @Test func aWindowMostlyOffTheDisplaysIsHidden() {
        #expect(sight([window(7, CGRect(x: 900, y: 100, width: 400, height: 300))]) == .covered)
    }

    @Test func stageManagersSmallPictureIsNotTheWindow() {
        let thumbnail = window(7, CGRect(x: 10, y: 300, width: 114, height: 147))
        let ownSize = CGSize(width: 1_024, height: 768)
        #expect(sight([thumbnail], ownSize: ownSize) == .inStrip)
        #expect(sight([thumbnail], ownSize: CGSize(width: 114, height: 147)) == .inSight)
        #expect(!WindowStream.isFullWindow(width: 228, height: 294, ownSize: ownSize))
        #expect(!WindowStream.isFullWindow(width: 2_048, height: 2_406, ownSize: ownSize))
        #expect(WindowStream.isFullWindow(width: 2_048, height: 1_536, ownSize: ownSize))
        #expect(WindowStream.isFullWindow(width: 1_024, height: 768, ownSize: ownSize))
    }

    @Test func aWindowOffScreenIsAwayAndAClosedOneIsGone() {
        let away = WindowSight.of(7, ownSize: nil, onScreen: [], exists: true, displays: [display], ignoring: [])
        let gone = WindowSight.of(7, ownSize: nil, onScreen: [], exists: false, displays: [display], ignoring: [])
        #expect(away == .away && away.hidden)
        #expect(gone == .gone && !gone.hidden)
    }

    @Test func tilesStackFromTheCornerTowardTheMiddle() {
        let area = CGRect(x: 0, y: 40, width: 1_000, height: 700)
        let size = CGSize(width: 220, height: 150)
        let front = StackLayout.frame(index: 0, size: size, corner: .bottomRight, in: area)
        let second = StackLayout.frame(index: 1, size: size, corner: .bottomRight, in: area)
        #expect(front.origin == CGPoint(x: 1_000 - 16 - 220, y: 40 + 16))
        #expect(second.origin == CGPoint(x: front.minX - 28, y: front.minY + 22))
        let topLeft = StackLayout.frame(index: 1, size: size, corner: .topLeft, in: area)
        #expect(topLeft.origin == CGPoint(x: 16 + 28, y: 740 - 16 - 150 - 22))
    }

    @Test func aThrowCarriesTheStackToTheCornerItWasThrownAt() {
        let areas = [CGRect(x: 0, y: 0, width: 1_000, height: 800)]
        let middle = CGPoint(x: 520, y: 400)
        #expect(
            StackLayout.corner(releasedAt: middle, velocity: CGVector(dx: -3_000, dy: 2_000), areas: areas)?.0
                == .topLeft)
        #expect(
            StackLayout.corner(releasedAt: CGPoint(x: 900, y: 80), velocity: .zero, areas: areas)?.0 == .bottomRight)
    }

    @Test func aSpringComesToRestAtItsTargetEvenOnSlowFrames() {
        var spring = TileSpring(position: .zero)
        let target = CGPoint(x: 300, y: -200)
        for _ in 0..<60 { spring.advance(toward: target, feel: .settle, seconds: 1.0 / 20) }
        #expect(spring.rests(at: target))
    }

    @Test func tilesFollowTheWindowsShapeWithinLimits() {
        #expect(LiveTile.cardSize(for: CGSize(width: 800, height: 600)) == CGSize(width: 220, height: 165))
        #expect(LiveTile.cardSize(for: CGSize(width: 2_000, height: 300)).height == 100)
        #expect(LiveTile.cardSize(for: CGSize(width: 300, height: 2_000)).height == 320)
    }
}
