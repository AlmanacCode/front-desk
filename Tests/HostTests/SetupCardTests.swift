// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import Foundation
import SwiftUI
import Testing
import Wire

@testable import Host

/// The cards under the menu bar item, Settings and Remove: each draws in light and dark (written to
/// SETUP_SHOTS for review), and the gate answers an agent before setup as 04 says.
@MainActor
struct SetupCardTests {
    private static let folder = ProcessInfo.processInfo.environment["SETUP_SHOTS"].map { URL(filePath: $0) }

    init() {
        Drawings.prepare()
    }

    /// An agent whose app is not installed wears its bundled brand mark; one with neither keeps its dot.
    @Test func withoutTheAppTheBrandMarkThenTheDot() throws {
        #expect(AgentIcons.icon(for: "Gemini") != nil)
        #expect(AgentIcons.icon(for: "Some Agent") == nil)
        try draw(
            HStack(spacing: 14) {
                ForEach(["Claude Code", "Codex", "Gemini", "Cursor", "Antigravity", "Some Agent"], id: \.self) {
                    AgentPill(name: $0, size: 12)
                }
            }
            .padding(12), NSSize(width: 760, height: 60), "66-agent-pills")
    }

    @Test func everyCardRenders() throws {
        let cards: [(String, SetupCard.Form)] = [
            ("60-card-contact", .contact(agent: "Claude Code", app: "Notes")),
            ("61-card-contact-any", .contact(agent: "Codex", app: nil)),
            ("62-card-carrying-on", .carryingOn(agent: "Claude Code", app: "Notes", session: SessionKey("s"))),
            ("63-card-fix-windows", .fix(.screenRecording)),
            ("64-card-fix-apps", .fix(.accessibility)),
        ]
        for (name, form) in cards {
            try draw(SetupCardView(card: .preview(form)), NSSize(width: SetupCard.width, height: 200), name)
        }
    }

    @Test func settingsAndRemoveRender() throws {
        let setup = Setup.preview(screen: .ready, agents: ["Claude Code", "Codex", "Gemini"])
        let model = HostModel(
            protection: ProtectedApps(
                ownBundleIDs: [],
                choices: ProtectedApps.Choices(
                    allowed: ["system-settings"],
                    added: [ProtectedApps.ChosenApp(bundleID: "com.example.bank", name: "Bank")])))
        model.update([
            PermissionStatus(permission: .accessibility, granted: true),
            PermissionStatus(permission: .screenRecording, granted: false),
        ])
        for tab in SettingsView.Tab.allCases {
            let view = SettingsView(
                model: model, setup: setup, actions: SettingsWindow.Actions(canCheckForUpdates: { true }),
                initialTab: tab)
            try draw(
                view, NSSize(width: SettingsWindow.size.width, height: 620),
                "70-settings-\(tab.rawValue.lowercased())")
        }
        try draw(
            RemoveSheet(appName: "Front Desk", actions: SettingsWindow.Actions()), NSSize(width: 440, height: 220),
            "71-remove-confirm")
        try draw(
            RemoveSheet(appName: "Front Desk", actions: SettingsWindow.Actions(), left: []),
            NSSize(width: 440, height: 200), "72-remove-done")
    }

    /// The ring that finds the menu bar item, drawn as it looks around the real glyph in a menu bar.
    @Test func theRingAroundTheMenuBarItemRenders() throws {
        let item = CGRect(x: 214, y: 12, width: 24, height: 22)
        let ring = DottedRing(around: item.insetBy(dx: -8, dy: -7))
        let bar = ZStack(alignment: .topLeading) {
            Rectangle().fill(Color(nsColor: .windowBackgroundColor).opacity(0.85)).frame(height: 46)
            HStack(spacing: 18) {
                ForEach(["wifi", "battery.100", "magnifyingglass"], id: \.self) {
                    Image(systemName: $0).font(.system(size: 14))
                }
            }
            .foregroundStyle(Ink.ink)
            .padding(.leading, 40)
            .padding(.top, 15)
            Image(nsImage: NameTagGlyph.image(.idle)).renderingMode(.template).foregroundStyle(Ink.ink)
                .position(x: item.midX, y: item.midY)
            SwiftUI.Path(ring.path)
                .stroke(
                    Color(hex: 0xA8305C),
                    style: StrokeStyle(lineWidth: DottedRing.dot, lineCap: .round, dash: [0, ring.spacing]))
        }
        try draw(
            bar.frame(width: 320, height: 60, alignment: .topLeading), NSSize(width: 320, height: 60),
            "67-menu-bar-ring")
    }

    /// The live view's name tag wears the same mark as setup: the agent's app icon when installed.
    @Test func theLiveViewTagWearsTheAgentsMark() throws {
        let size = NSSize(width: 300, height: 210)
        let tile = TileView(
            nameTag: "Claude Code", mark: AgentIcons.icon(for: "Claude Code"), hue: NSColor(AgentHue.of("Claude Code")),
            icon: NSWorkspace.shared.icon(forFile: "/System/Applications/TextEdit.app"),
            pointer: TileView.Pointer(down: { _ in }, dragged: { _ in }, up: { _ in }), stop: {}, hide: {})
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = tile
        tile.frame = NSRect(origin: .zero, size: size)
        tile.showPlaceholder(nil)
        tile.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        let bitmap = try #require(tile.bitmapImageRepForCachingDisplay(in: tile.bounds))
        tile.cacheDisplay(in: tile.bounds, to: bitmap)
        guard let folder = Self.folder, let data = bitmap.representation(using: .png, properties: [:]) else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appending(path: "65-live-view-tag.png"))
    }

    /// The card hangs under the menu bar item with its right edge lined up, and stays on the display.
    @Test func theCardHangsUnderTheMenuBarItem() {
        let screen = NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1_280, height: 800)
        let item = NSRect(x: area.maxX - 300, y: area.maxY, width: 24, height: 24)
        let frame = SetupCard.frame(size: NSSize(width: 400, height: 160), under: item, on: screen)
        #expect(frame.maxY <= item.minY)
        #expect(frame.minX >= area.minX && frame.maxX <= area.maxX)
        #expect(abs(frame.maxX - (item.maxX + 12)) < 1)
    }

    /// Before setup an agent's call shows the first-contact card, naming the app, and answers
    /// `setup_in_progress` at its shell's limit; after "Not now" the next call answers
    /// `setup_declined` without a card.
    @Test func beforeSetupAnAgentWaitsThenIsDeclined() async throws {
        let setup = Setup.preview(screen: .hello)
        guard !setup.decision.allowsApps, !setup.isFinished else { return }
        let card = SetupCard(onScreen: false)
        let gate = SetupGate(setup: setup, card: card)
        defer { UserDefaults.standard.removeObject(forKey: "setupDeclinedAt") }
        UserDefaults.standard.removeObject(forKey: "setupDeclinedAt")
        let waiting = await gate.admit(
            agent: "Claude Code", session: SessionKey("s"), app: "Notes", shell: .codex,
            deadline: Deadline(fromNow: .milliseconds(1_600)))
        #expect(waiting?.type == .setupInProgress)
        #expect(waiting?.exitStatus == 75)
        #expect(waiting?.detail.contains("in Finder to finish setup") == true)
        #expect(card.form == .contact(agent: "Claude Code", app: "Notes"))
        #expect(card.needsYou)
        gate.declined()
        #expect(card.form == nil)
        let declined = await gate.admit(
            agent: "Claude Code", session: SessionKey("s"), app: "Notes", shell: .codex,
            deadline: Deadline(fromNow: .seconds(5)))
        #expect(declined?.type == .setupDeclined)
        #expect(declined?.exitStatus == 77)
        #expect(card.form == nil)
    }

    private func draw(_ view: some View, _ size: NSSize, _ name: String) throws {
        for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered,
                defer: false)
            window.appearance = NSAppearance(named: appearance)
            let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            hosting.frame = NSRect(origin: .zero, size: size)
            window.contentView = hosting
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.8))
            let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            guard let folder = Self.folder, let data = bitmap.representation(using: .png, properties: [:]) else {
                continue
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appending(path: "\(name)-\(suffix).png"))
        }
    }
}

/// What drawings need that a test process lacks: the brand marks from the source tree, and the
/// app's own icon as scripts/build-app built it, when one has been built.
@MainActor
enum Drawings {
    static func prepare() {
        let repository = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        AgentIcons.marksFolder = repository.appending(path: "resources/agent-marks")
        let built = repository.appending(path: ".build/icon")
        if let icns = FileManager.default.enumerator(at: built, includingPropertiesForKeys: nil)?
            .compactMap({ $0 as? URL }).first(where: { $0.lastPathComponent == "AppIcon.icns" }),
            let icon = NSImage(contentsOf: icns)
        {
            NSApplication.shared.applicationIconImage = icon
        }
    }
}
