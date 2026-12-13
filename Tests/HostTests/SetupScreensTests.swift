// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Foundation
import SwiftUI
import Testing
import Wire

@testable import Host

/// Draws every setup screen in light and dark. Each must render; with SETUP_SHOTS set to a folder,
/// the pictures are written there for design review.
@MainActor
struct SetupScreensTests {
    private static let folder = ProcessInfo.processInfo.environment["SETUP_SHOTS"].map { URL(filePath: $0) }

    init() {
        Drawings.prepare()
    }

    private static var screens: [(String, Setup)] {
        let now = ContinuousClock.now
        return [
            ("10-hello", .preview(screen: .hello)),
            ("12-trip-announce", .preview(screen: .trip)),
            ("13-trip-prompt", .preview(screen: .trip, phase: .prompt)),
            ("14-trip-settings", .preview(screen: .trip, phase: .settings(since: now))),
            ("15-trip-stamped", .preview(screen: .trip, phase: .stamped(at: now), stamps: [.accessibility])),
            (
                "16-trip-screen", .preview(screen: .trip, current: .screenRecording, stamps: [.accessibility])
            ),
            (
                "17-trip-both",
                .preview(
                    screen: .trip, current: .screenRecording, phase: .stamped(at: now),
                    stamps: [.accessibility, .screenRecording])
            ),
            ("18-trip-away", .preview(screen: .trip, phase: .away)),
            ("20-watch-writing", .preview(screen: .watch, practice: .preview(stage: .writing))),
            (
                "21-watch-covered",
                .preview(screen: .watch, practice: .preview(stage: .covered))
            ),
            (
                "22-watch-stop",
                .preview(
                    screen: .watch,
                    practice: .preview(
                        stage: .stopPrompt, held: PracticeRun.HeldKeys(control: true, command: true))
                )
            ),
            (
                "23-watch-coach",
                .preview(screen: .watch, practice: .preview(stage: .stopPrompt, coach: true))
            ),
            ("24-watch-stopped", .preview(screen: .watch, practice: .preview(stage: .stopped))),
            (
                "25-watch-failed",
                .preview(screen: .watch, practice: .preview(stage: .failed(.command("type", status: 69), attempts: 1)))
            ),
            (
                "26-watch-never-stopped",
                .preview(screen: .watch, practice: .preview(stage: .failed(.neverStopped, attempts: 2)))
            ),
            ("28-browser-waiting", .preview(screen: .browser)),
            (
                "29-browser-connected",
                .preview(
                    screen: .browser,
                    browserProfiles: [
                        BrowserProfileInfo(
                            id: "chrome:Profile 1", browser: "Chrome", profile: "Personal",
                            fileAccessAllowed: true, verifiedUploads: true, tabCount: 7, attachedCount: 0)
                    ])
            ),
            ("30-ready", .preview(screen: .ready, agents: ["Claude Code", "Codex", "Gemini"])),
            (
                "32-ready-browser",
                .preview(
                    screen: .ready, agents: ["Claude Code", "Codex", "Gemini"],
                    browserProfiles: [
                        BrowserProfileInfo(
                            id: "chrome:Profile 1", browser: "Chrome", profile: "Personal",
                            fileAccessAllowed: true, verifiedUploads: true, tabCount: 7, attachedCount: 0)
                    ])
            ),
            ("31-ready-none", .preview(screen: .ready)),
            (
                "33-ready-menu-hidden",
                .preview(screen: .ready, agents: ["Claude Code", "Codex", "Gemini"], menuItemSeen: false)
            ),
            ("40-fixed", .preview(screen: .fixed, mode: .fix, stamps: [.accessibility, .screenRecording])),
        ]
    }

    @Test func everyScreenRendersInLightAndDark() throws {
        for (name, setup) in Self.screens {
            for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
                let size = setup.screen == .watch ? SetupWindow.watchSize : SetupWindow.size
                let image = render(SetupView(setup: setup), size: size, appearance: appearance)
                #expect(image != nil, "\(name) did not render")
                try write(image, "\(name)-\(suffix)")
            }
        }
    }

    @Test func browserSetupScreensRenderInLightAndDark() throws {
        let targets = Set(["12-trip-announce", "16-trip-screen", "28-browser-waiting", "29-browser-connected"])
        let selected = Self.screens.filter { targets.contains($0.0) }
        for (name, setup) in selected {
            for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
                let image = render(SetupView(setup: setup), size: SetupWindow.size, appearance: appearance)
                #expect(image != nil, "\(name) did not render")
                try write(image, "\(name)-\(suffix)")
            }
        }
    }

    /// The postcard and Watch it work's window always get a place, whatever the display: side by
    /// side when there is room, overlapping at the edges when not, on a display above the main one
    /// as on the main one.
    @Test func thePostcardAlwaysFindsAPlace() {
        let displays = [
            NSRect(x: 0, y: 0, width: 1_512, height: 944),
            // A second display above the main one: positive y, in the global coordinates.
            NSRect(x: -200, y: 982, width: 2_560, height: 1_415),
            NSRect(x: 0, y: 0, width: 1_024, height: 640),
        ]
        for area in displays {
            let room = SetupWindow.watchLayout(in: area)
            #expect(area.contains(room.postcard), "the postcard leaves \(area)")
            #expect(area.contains(room.window), "the window leaves \(area)")
            #expect(room.window.width > room.postcard.width && room.window.height > room.postcard.height)
            if area.width >= 1_200 { #expect(!room.window.intersects(room.postcard)) }
        }
    }

    @Test func theGuideCardRendersForEveryPhase() throws {
        let now = ContinuousClock.now
        let phases: [(String, Setup)] = [
            ("50-card-prompt", .preview(screen: .trip, phase: .prompt)),
            ("51-card-settings", .preview(screen: .trip, phase: .settings(since: now))),
            (
                "52-card-announce-screen",
                .preview(
                    screen: .trip, current: .screenRecording, phase: .announce(at: now), stamps: [.accessibility])
            ),
            ("53-card-stamped", .preview(screen: .trip, phase: .stamped(at: now), stamps: [.accessibility])),
        ]
        for (name, setup) in phases {
            for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
                let image = render(GuideCardView(setup: setup), size: GuideCard.size, appearance: appearance)
                #expect(image != nil)
                try write(image, "\(name)-\(suffix)")
            }
        }
    }

    private func render(_ view: some View, size: NSSize, appearance: NSAppearance.Name) -> NSBitmapImageRep? {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.6))
        guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        return bitmap
    }

    private func write(_ bitmap: NSBitmapImageRep?, _ name: String) throws {
        guard let folder = Self.folder, let data = bitmap?.representation(using: .png, properties: [:]) else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appending(path: "\(name).png"))
    }
}
