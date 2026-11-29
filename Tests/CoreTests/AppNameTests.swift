// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Core

/// An agent names an app the way it reads it in `apps`, in any case, with or without `.app`, and
/// by the bundle's own name when the display name is localised.
struct AppNameTests {
    private let whatsApp = App(
        pid: 9, name: "\u{200E}WhatsApp", bundleID: "net.whatsapp.WhatsApp", path: "/Applications/WhatsApp.app")
    private let calculator = App(
        pid: 11, name: "Rechner", bundleID: "com.apple.calculator", path: "/System/Applications/Calculator.app")

    private func find(_ name: String) async throws -> App {
        let engine = ScriptedEngine()
        await engine.adding([whatsApp, calculator])
        return try await AppFinder(engine: engine, mac: .calm()).app(
            named: name, deadline: Deadline(fromNow: .seconds(5)), vet: { _ in }
        ).app
    }

    @Test func exactRunningAppCanBeResolvedWithoutInstalledDiscovery() async throws {
        let engine = ScriptedEngine()
        let app = App(pid: 99, name: "Fixture", bundleID: "test.fixture")
        var mac = MacAccess.calm()
        mac.runningApps = { [app] }
        let chosen = try await AppFinder(engine: engine, mac: mac).app(
            named: "Fixture", deadline: Deadline(fromNow: .seconds(1))
        ) { _ in }
        #expect(chosen.app == app && !chosen.launched)
        #expect(await engine.launched.isEmpty)
    }

    @Test func aUserInstalledAppCanBeChosenThroughItsRealApplicationsFolder() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        let folder = root.appending(path: "Applications")
        let bundle = folder.appending(path: "Sample.app")
        let link = root.appending(path: "catalog")
        try files.createDirectory(at: bundle, withIntermediateDirectories: true)
        defer { #expect(throws: Never.self) { try files.removeItem(at: root) } }
        try files.createSymbolicLink(at: link, withDestinationURL: folder)
        let app = App(
            pid: App.notRunning, name: "Sample", bundleID: "local.sample",
            path: link.appending(path: "Sample.app").path)
        let engine = ScriptedEngine()
        await engine.adding([app])
        var mac = MacAccess.calm()
        mac.launch = { await engine.open($0) }
        let finder = AppFinder(engine: engine, mac: mac)
        let elsewhere = root.appending(path: "Other/Sample.app").path
        await #expect(throws: CallError.appNotFound(name: elsewhere)) {
            try await finder.app(named: elsewhere, deadline: Deadline(fromNow: .seconds(5)), vet: { _ in })
        }
        let selected = try await finder.app(
            named: bundle.path, deadline: Deadline(fromNow: .seconds(5)), vet: { _ in })
        #expect(selected.launched)
        #expect(await engine.launched == [app])
    }

    @Test func anInvisibleMarkLeavesTheName() {
        #expect(whatsApp.name == "WhatsApp")
        #expect(DisplayName.visible("\u{2068}Founders\u{2069} ") == "Founders")
    }

    @Test(arguments: ["WhatsApp", "whatsapp", "\u{200E}WhatsApp", "WhatsApp.app", "net.whatsapp.WhatsApp"])
    func whatsAppIsFoundByEveryNameItShows(_ name: String) async throws {
        #expect(try await find(name).bundleID == "net.whatsapp.WhatsApp")
    }

    @Test func aLocalisedAppIsFoundByItsBundleName() async throws {
        #expect(try await find("Calculator").bundleID == "com.apple.calculator")
        #expect(try await find("rechner").bundleID == "com.apple.calculator")
    }

    @Test func accentsAndWidthDoNotMatter() {
        #expect(DisplayName.key("Café") == DisplayName.key("cafe"))
        #expect(DisplayName.key("ＷｈａｔｓＡｐｐ") == DisplayName.key("whatsapp"))
    }

    @Test func anUnknownNameIsStillNotFound() async {
        await #expect(throws: CallError.self) { try await find("WhatsApp Business") }
    }
}
