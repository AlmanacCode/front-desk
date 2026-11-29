// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import CoreGraphics
import Testing

@testable import Engine

struct ScreenshotTargetTests {
    @Test func changingBackingScaleOrResolutionRequiresTheLatestScreenshot() {
        let window = Window(pid: 7, number: 40, title: "Fixture")
        let frame = CGRect(x: 150, y: 100, width: 400, height: 300)
        let retinalBounds = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let retina = ScreenshotTarget.Display(
            id: 1, bounds: retinalBounds, pixelWidth: 2560, pixelHeight: 1600, mode: 1)
        let external = ScreenshotTarget.Display(
            id: 2, bounds: CGRect(x: 1280, y: 0, width: 1920, height: 1080),
            pixelWidth: 1920, pixelHeight: 1080, mode: 2)
        let displays = [retina, external]
        let capture = ScreenshotTarget.Frame(frame: frame, displays: displays)
        let shot = ScreenshotTarget(window: window, geometry: capture)

        #expect(shot.matches(ScreenshotTarget.Frame(frame: frame.offsetBy(dx: 50, dy: 20), displays: displays)))
        let moved = ScreenshotTarget.Frame(frame: frame.offsetBy(dx: 1280, dy: 0), displays: displays)
        #expect(!shot.matches(moved))
        #expect(ScreenshotTarget(window: window, geometry: moved).matches(moved))

        let oneX = ScreenshotTarget.Display(
            id: 1, bounds: retinalBounds, pixelWidth: 1280, pixelHeight: 800, mode: 3)
        #expect(!shot.matches(ScreenshotTarget.Frame(frame: frame, displays: [oneX, external])))
        let resized = ScreenshotTarget.Display(
            id: 1, bounds: CGRect(x: 0, y: 0, width: 1440, height: 900), pixelWidth: 2880, pixelHeight: 1800, mode: 4)
        #expect(!shot.matches(ScreenshotTarget.Frame(frame: frame, displays: [resized, external])))
        #expect(!shot.matches(nil))
    }
}
