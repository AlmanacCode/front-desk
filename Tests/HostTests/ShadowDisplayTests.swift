// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import CoreGraphics
import Foundation
import Testing

@testable import Host

@MainActor
@Suite("ShadowDisplay")
struct ShadowDisplayTests {
    @Test("places shadow display diagonally off the bottom-right corner of the main screen")
    func cornerOriginMath() {
        let origin = ShadowDisplay.cornerOrigin(for: CGRect(x: 0, y: 0, width: 1470, height: 956))
        #expect(origin.x == 1469)
        #expect(origin.y == 955)
    }

    @Test("AppOpening allows Chromium/Electron launch when ShadowDisplay is enabled and refuses when disabled")
    func appOpeningUsesShadowDisplay() throws {
        let suite = "front-desk-shadow-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let folder = FileManager.default.temporaryDirectory.appending(path: "fd-shadow-\(UUID())")
        defer {
            do { try FileManager.default.removeItem(at: folder) } catch {}
        }

        let appURL = folder.appending(path: "Chat.app")
        let resources = appURL.appending(path: "Contents/Frameworks/Electron Framework.framework/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try Data().write(to: resources.appending(path: "chrome_100_percent.pak"))
        try FileManager.default.createDirectory(
            at: appURL.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
        let app = App(
            pid: App.notRunning, name: "Chat", bundleID: "test.Chat", path: appURL.path(percentEncoded: false))

        let front = FrontKeeper(
            keyboard: KeyboardKeeper(
                senses: KeyboardKeeper.Senses(
                    read: { KeyboardFocus(front: 1) }, activate: { _ in }, throughEngine: { _, _ in }, cancelEngine: {},
                    responsible: { _ in nil }, readsKeyFocus: true),
                onReport: { _ in }))

        let shadow = ShadowDisplay(defaults: defaults)
        let opening = AppOpening(store: folder.appending(path: "opens-in-front.json"), front: front, shadow: shadow)

        if shadow.isAvailable {
            #expect(shadow.canHost)
            #expect(!opening.opensInFront(app))

            // A virtual display can move a window but cannot prevent self-activation.
            let store = folder.appending(path: "opens-in-front.json")
            try Data(#"{"apps":["test.Chat"]}"#.utf8).write(to: store)
            let learned = AppOpening(store: store, front: front, shadow: shadow)
            #expect(learned.opensInFront(app))
        }

        shadow.setEnabled(false)
        #expect(!shadow.canHost)
        #expect(opening.opensInFront(app))
    }

    @Test("creates and cleanly tears down a real virtual display when opt-in live test is enabled")
    func lifecycleCreateAndTearDown() async throws {
        let suite = "front-desk-shadow-life-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let shadow = ShadowDisplay(defaults: defaults)
        #expect(!shadow.isActive)
        #expect(shadow.displayID == nil)

        // Mutating WindowServer's live display list stalls parallel timing tests; run opt-in only.
        guard ProcessInfo.processInfo.environment["FRONT_DESK_LIVE_DISPLAY_TEST"] == "1", shadow.isAvailable else {
            return
        }

        if let bounds = await shadow.ensureActive() {
            #expect(shadow.isActive)
            if bounds.width > 0 {
                #expect(Int(bounds.width.rounded()) == Int(ShadowDisplay.defaultWidth))
                #expect(Int(bounds.height.rounded()) == Int(ShadowDisplay.defaultHeight))
            }
        }

        shadow.tearDown()
        #expect(!shadow.isActive)
        #expect(shadow.displayID == nil)
    }
}
