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

    @Test func pdfPathOnlySelectsTheExactAlreadyOpenWindow() async throws {
        let engine = ScriptedEngine()
        var mac = MacAccess.calm()
        let app = App(
            pid: 33, name: "Preview", bundleID: "com.apple.Preview", path: "/System/Applications/Preview.app/")
        let window = Window(pid: 33, number: 45, title: "Identical.pdf")
        mac.runningApps = { [app] }
        mac.documentWindow = { pid, path in
            pid == 33 && path == "/A/Identical.pdf" ? window : nil
        }
        let finder = AppFinder(engine: engine, mac: mac)
        let deadline = Deadline(fromNow: .seconds(3))
        let found = try await finder.app(named: "/A/Identical.pdf", deadline: deadline) { _ in }
        #expect(found.window == window && found.byTitle && !found.launched)
        await #expect(throws: DocumentTarget.unconfirmed) {
            try await finder.app(named: "/B/Identical.pdf", deadline: deadline) { _ in }
        }
        #expect(await engine.launched.isEmpty)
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

    @Test func theWindowedInstanceWinsAndEveryProcessIsStillAddressable() async throws {
        let engine = ScriptedEngine()
        let first = App(pid: 98, name: "Fixture", bundleID: "test.fixture")
        let second = App(pid: 99, name: "Fixture", bundleID: "test.fixture")
        let title = "Scratch https://example.test/page?token=fixture-secret&view=small"
        let win = Window(pid: second.pid, number: 90, title: title)
        await engine.adding([first, second])
        await engine.listingAlso([WindowListing(window: win, zIndex: 1, onScreen: true)])
        let finder = AppFinder(engine: engine, mac: .calm())
        let deadline = Deadline(fromNow: .seconds(5))
        let catalog = try await finder.catalog(deadline: deadline)
        #expect(catalog.filter { $0.bundleID == first.bundleID }.map(\.pid) == [98, 99])
        #expect(try await finder.app(named: "Fixture", deadline: deadline) { _ in }.app == second)
        let byPID = try await finder.app(named: "pid:98", deadline: deadline) { _ in }
        #expect(byPID.app == first && !byPID.launched)
        let selected = try await finder.window(titled: "view=small", of: first, deadline: deadline)
        #expect(selected.app == second && selected.window == win)
        await #expect(throws: CallError.self) {
            try await finder.window(titled: "view=small", of: first, deadline: deadline, acrossProcesses: false)
        }
        let byTitle = try await finder.app(named: PrivateText.redact(title), deadline: deadline) { _ in }
        #expect(byTitle.window == win && !byTitle.launched)
        #expect(PrivateText.redact(title) == "Scratch https://example.test/page?token=[redacted]&view=small")
    }

    @Test func aLiteralWindowTitleBeatsAnEarlierFoldedMatch() async throws {
        let engine = ScriptedEngine()
        let app = App(pid: 7, name: "Notes")
        let near = Window(pid: app.pid, number: 71, title: "Budget")
        let exact = Window(pid: app.pid, number: 72, title: "budget")
        await engine.listingAlso([
            WindowListing(window: near, zIndex: 2, onScreen: true),
            WindowListing(window: exact, zIndex: 1, onScreen: true),
        ])
        let finder = AppFinder(engine: engine, mac: .calm())
        let selected = try await finder.window(titled: "budget", of: app, deadline: Deadline(fromNow: .seconds(5)))
        #expect(selected.window == exact)
    }

    @Test func explicitPathLaunchesThatBundleAndChecksApprovalBeforeLaunch() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let bundle = folder.appending(path: "Outside Scan.app")
        let contents = bundle.appending(path: "Contents")
        let executables = contents.appending(path: "MacOS")
        try FileManager.default.createDirectory(at: executables, withIntermediateDirectories: true)
        let plist = [
            "CFBundleExecutable": "Fixture", "CFBundleIdentifier": "test.outside-scan",
            "CFBundleName": "Outside Scan", "CFBundlePackageType": "APPL",
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))
        let executable = executables.appending(path: "Fixture")
        try Data().write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let engine = ScriptedEngine()
        let other = App(pid: 99, name: "Other copy", bundleID: "test.outside-scan", path: "/Applications/Other.app")
        var mac = MacAccess.calm()
        mac.runningApps = { [other] }
        mac.unapprovedLaunchPath = { $0.path }
        let deadline = Deadline(fromNow: .seconds(1))
        let path = bundle.resolvingSymlinksInPath().path
        await #expect(
            throws: CallError.appNeedsOpen(
                App(pid: App.notRunning, name: "Outside Scan", bundleID: other.bundleID, path: path))
        ) {
            try await AppFinder(engine: engine, mac: mac).app(named: bundle.path, deadline: deadline) { _ in }
        }
        #expect(await engine.launched.isEmpty)

        mac.unapprovedLaunchPath = { _ in nil }
        mac.launch = { app throws(EngineError) in await engine.open(app) }
        let chosen = try await AppFinder(engine: engine, mac: mac).app(named: bundle.path, deadline: deadline) { app in
            #expect(app.bundleID == other.bundleID)
        }
        #expect(chosen.launched)
        #expect(await engine.launched.map(\.path) == [path])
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
