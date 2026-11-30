// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Host

/// The host's side of the Chrome extension: an order goes to the relay's open request, its answer
/// comes in the relay's next one, and every way it can end says whether Chrome was asked.
struct BrowserBridgeTests {
    private let page = OpenPage(url: "https://example.com")
    private let made = BrowserWindow(id: 9, left: 300, top: 200, width: 700, height: 500)

    private func connected(_ bridge: BrowserBridge) async -> Int {
        let relay = await bridge.newRelay()
        Task {
            _ = await bridge.exchange(
                BrowserRequest(hello: BrowserHello(version: "1.0.0")), from: relay, wait: .seconds(30))
        }
        while !(await bridge.isConnected) { await Task.yield() }
        return relay
    }

    @Test func anOrderReachesTheRelayAndItsAnswerComesBack() async {
        let bridge = BrowserBridge()
        let relay = await bridge.newRelay()
        async let first = bridge.exchange(
            BrowserRequest(hello: BrowserHello(version: "1.0.0")), from: relay, wait: .seconds(30))
        while !(await bridge.isConnected) { await Task.yield() }
        async let outcome = bridge.open(page, timeout: .seconds(30))
        let order = await first
        #expect(order?.open == page)
        let id = order?.id ?? -1
        async let next = bridge.exchange(
            BrowserRequest(answer: BrowserAnswer(id: id, window: made)), from: relay, wait: .milliseconds(10))
        #expect(await outcome == .answered(BrowserAnswer(id: id, window: made)))
        #expect(await next == nil)
    }

    @Test func withNoRelayChromeIsNotAsked() async {
        #expect(await BrowserBridge().open(page, timeout: .seconds(1)) == .notConnected)
    }

    @Test func aRelayThatClosesAfterTakingAnOrderLeavesItsOutcomeUnknown() async {
        let bridge = BrowserBridge()
        let relay = await bridge.newRelay()
        async let first = bridge.exchange(
            BrowserRequest(hello: BrowserHello(version: "1.0.0")), from: relay, wait: .seconds(30))
        while !(await bridge.isConnected) { await Task.yield() }
        async let outcome = bridge.open(page, timeout: .seconds(30))
        #expect(await first != nil)
        await bridge.detach(relay)
        #expect(await outcome == .unanswered)
        #expect(await !bridge.isConnected)
    }

    @Test func anOrderNoRequestTakesInTimeRanNowhere() async {
        let bridge = BrowserBridge()
        let relay = await bridge.newRelay()
        // The relay says hello, and its request runs out before any order.
        #expect(
            await bridge.exchange(
                BrowserRequest(hello: BrowserHello(version: "1.0.0")), from: relay, wait: .milliseconds(1)) == nil)
        #expect(await bridge.open(page, timeout: .milliseconds(20)) == .notTaken)
    }

    @Test func theNewestRelayTakesTheOrders() async {
        let bridge = BrowserBridge()
        _ = await connected(bridge)
        let newer = await bridge.newRelay()
        async let request = bridge.exchange(
            BrowserRequest(hello: BrowserHello(version: "1.0.0")), from: newer, wait: .seconds(30))
        // The newer relay's request is the one waiting once its hello is in.
        try? await Task.sleep(for: .milliseconds(20))
        async let outcome = bridge.open(page, timeout: .seconds(30))
        let order = await request
        #expect(order?.open == page)
        _ = await bridge.exchange(
            BrowserRequest(answer: BrowserAnswer(id: order?.id ?? -1, window: made)), from: newer,
            wait: .milliseconds(1))
        #expect(await outcome == .answered(BrowserAnswer(id: order?.id ?? -1, window: made)))
    }
}

/// Chrome finds the extension's host through one manifest file; Front Desk writes it only where
/// Chrome keeps its data, and Remove takes away exactly that file.
struct ChromeHostManifestTests {
    private func home() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appending(path: "cu-chrome-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }

    @Test func theManifestNamesThisCommandAndOnlyTheExtension() throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(
            at: home.appending(path: "Library/Application Support/Google/Chrome"), withIntermediateDirectories: true)
        var written: Set<String> = []
        let manifest = ChromeHostManifest(home: home, command: "/Applications/Front Desk.app/Contents/Helpers/computer")
        let file = try #require(manifest.install(written: &written))
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        #expect(object?["name"] as? String == ChromeExtension.hostName)
        #expect(object?["path"] as? String == "/Applications/Front Desk.app/Contents/Helpers/computer")
        #expect(object?["type"] as? String == "stdio")
        #expect(object?["allowed_origins"] as? [String] == [ChromeExtension.origin])
        #expect(written.contains(file.path(percentEncoded: false)))

        let left = Removal.undo(
            written, home: home, command: "/computer", skill: nil, chromeHost: try manifest.contents())
        #expect(left.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
        #expect(
            FileManager.default.fileExists(
                atPath: home.appending(path: "Library/Application Support/Google/Chrome").path))
    }

    @Test func withoutChromeNothingIsWritten() throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        var written: Set<String> = []
        #expect(ChromeHostManifest(home: home, command: "/computer").install(written: &written) == nil)
        #expect(written.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: home.appending(path: "Library").path))
    }

    @Test func removeKeepsAManifestSomeoneElseChanged() throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(
            at: home.appending(path: "Library/Application Support/Google/Chrome"), withIntermediateDirectories: true)
        var written: Set<String> = []
        let manifest = ChromeHostManifest(home: home, command: "/computer")
        let file = try #require(manifest.install(written: &written))
        try Data("{}".utf8).write(to: file)
        let left = Removal.undo(
            written, home: home, command: "/computer", skill: nil, chromeHost: try manifest.contents())
        #expect(left.contains(file.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }
}
