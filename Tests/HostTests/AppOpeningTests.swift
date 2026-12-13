// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Testing

@testable import Host

/// What the host knows about an app before it opens it: apps built on Chromium and apps it saw come
/// forward by themselves open in front; every other app opens behind.
@MainActor
struct AppOpeningTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "fd-opening-\(UUID())")
    private let front = FrontKeeper(
        keyboard: KeyboardKeeper(
            senses: KeyboardKeeper.Senses(
                read: { KeyboardFocus(front: 1) }, activate: { _ in }, throughEngine: { _, _ in }, cancelEngine: {},
                responsible: { _ in nil }, readsKeyFocus: true),
            onReport: { _ in }))

    /// A bundle with these frameworks; one named "… Framework" ships Chromium's resource pack.
    private func bundle(_ name: String, frameworks: [String]) throws -> App {
        let url = folder.appending(path: "\(name).app")
        for framework in frameworks {
            let resources = url.appending(path: "Contents/Frameworks/\(framework).framework/Resources")
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            if framework.hasSuffix(" Framework") {
                try Data().write(to: resources.appending(path: "chrome_100_percent.pak"))
            }
        }
        try FileManager.default.createDirectory(
            at: url.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
        return App(pid: App.notRunning, name: name, bundleID: "test.\(name)", path: url.path(percentEncoded: false))
    }

    @Test func anAppBuiltOnChromiumOpensInFront() throws {
        let opening = AppOpening(store: folder.appending(path: "opens-in-front.json"), front: front)
        #expect(opening.opensInFront(try bundle("Chat", frameworks: ["Electron Framework", "Squirrel"])))
        #expect(opening.opensInFront(try bundle("Browser", frameworks: ["Browser Framework"])))
        #expect(!opening.opensInFront(try bundle("Notes", frameworks: ["Sparkle"])))
    }

    @Test func anAppSeenComingForwardOpensInFrontFromThenOn() throws {
        let store = folder.appending(path: "opens-in-front.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"apps":["test.Info"]}"#.utf8).write(to: store)
        let opening = AppOpening(store: store, front: front)
        #expect(opening.opensInFront(try bundle("Info", frameworks: [])))
        #expect(!opening.opensInFront(try bundle("Chess", frameworks: [])))
    }

    @Test func anUnreadableRecordForgetsNothingElse() throws {
        let store = folder.appending(path: "opens-in-front.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store)
        let opening = AppOpening(store: store, front: front)
        #expect(opening.opensInFront(try bundle("Chat", frameworks: ["Electron Framework"])))
        #expect(!opening.opensInFront(try bundle("Chess", frameworks: [])))
    }
}

/// What the host does when an app comes to the front.
struct FrontKeeperTests {
    @MainActor @Test func earlyActivationMustMatchTheNewlyLaunchedBundle() {
        let start = Date()
        let bundle = URL(filePath: "/Applications/Chat.app")
        let launch = FrontKeeper.Launch(url: bundle, start: start)
        let now = start.addingTimeInterval(1)
        #expect(launch.matches(bundle, launched: start.addingTimeInterval(0.01), now: now))
        #expect(!launch.matches(bundle, launched: start.addingTimeInterval(-1), now: now))
        #expect(!launch.matches(URL(filePath: "/Applications/Other.app"), launched: start, now: now))
        #expect(!launch.matches(bundle, launched: nil, now: now))
        #expect(!launch.matches(bundle, launched: start, now: start.addingTimeInterval(60)))
    }

    @Test func anAgentsAppThatCameForwardByItselfIsPutBehind() {
        #expect(FrontKeeper.response(agents: true, taker: .app, ordinary: true) == .giveBack)
    }

    @Test func thePersonsSwitchIsTheirs() {
        #expect(FrontKeeper.response(agents: true, taker: .person, ordinary: true) == .personsChoice)
        #expect(FrontKeeper.response(agents: false, taker: .app, ordinary: true) == .personsChoice)
    }

    @Test func aSecurityPromptIsNeverPushedBack() {
        #expect(FrontKeeper.response(agents: true, taker: .app, ordinary: false) == .leave)
    }
}
