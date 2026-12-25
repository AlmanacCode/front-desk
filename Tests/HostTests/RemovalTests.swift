// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing

@testable import Host

/// Remove takes away exactly what setup recorded writing: files, the `computer` link while it is
/// ours, and folders it made once they are empty. Anything else stays.
struct RemovalTests {
    /// Taking a carried copy out would break the app around it.
    @Test func leavesACarriedCopyInItsApp() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "cu-carried-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let app = root.appending(path: "Almanac.app/Contents/Helpers/Almanac Computer Use.app")
        try files.createDirectory(at: app, withIntermediateDirectories: true)
        #expect(Removal.trash(app).isEmpty)
        #expect(files.fileExists(atPath: app.path))
    }

    @Test func keepsAnEditedSkillAndAFolderManagedElsewhere() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "cu-removal-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let home = root.appending(path: "home")
        let dotfiles = root.appending(path: "dotfiles")
        let local = home.appending(path: ".claude/skills/computer")
        let elsewhere = dotfiles.appending(path: "skills/computer")
        for folder in [local, elsewhere] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try files.createSymbolicLink(at: home.appending(path: ".agents"), withDestinationURL: dotfiles)
        let edited = local.appending(path: "SKILL.md")
        let linked = home.appending(path: ".agents/skills/computer/SKILL.md")
        try Data("replacement".utf8).write(to: edited)
        try Data("skill".utf8).write(to: elsewhere.appending(path: "SKILL.md"))

        let left = Removal.undo(
            [edited.path, linked.path], home: home, command: "/computer", skill: Data("skill".utf8))
        #expect(Set(left) == [edited.path, linked.path])
        #expect(try String(contentsOf: edited, encoding: .utf8) == "replacement")
        #expect(try String(contentsOf: linked, encoding: .utf8) == "skill")
    }

    @Test func removesWhatSetupWroteAndNothingElse() throws {
        let files = FileManager.default
        let home = files.temporaryDirectory.appending(path: "cu-removal-\(UUID().uuidString.prefix(8))")
        defer { try? files.removeItem(at: home) }
        let skills = home.appending(path: ".claude/skills")
        let ours = skills.appending(path: "computer")
        let theirs = home.appending(path: ".gemini/skills/computer")
        let bin = home.appending(path: ".local/bin")
        for folder in [ours, theirs, bin] { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data("skill".utf8).write(to: ours.appending(path: "SKILL.md"))
        try Data("skill".utf8).write(to: theirs.appending(path: "SKILL.md"))
        // Someone else's file, later, in a folder setup made.
        try Data("mine".utf8).write(to: theirs.appending(path: "notes.md"))
        let command = "/Applications/Front Desk.app/Contents/Helpers/computer"
        try files.createSymbolicLink(atPath: bin.appending(path: "computer").path, withDestinationPath: command)
        let elsewhere = home.appending(path: "bin")
        try files.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try files.createSymbolicLink(
            atPath: elsewhere.appending(path: "computer").path, withDestinationPath: "/usr/local/bin/other")

        let written: Set<String> = [
            skills.path, ours.path, ours.appending(path: "SKILL.md").path,
            theirs.path, theirs.appending(path: "SKILL.md").path,
            bin.path, bin.appending(path: "computer").path, elsewhere.appending(path: "computer").path,
            home.appending(path: "gone.md").path,
        ]
        try Data("keep".utf8).write(to: home.appending(path: "gone.md"))
        let left = Removal.undo(written, home: home, command: command, skill: Data("skill".utf8))

        #expect(!files.fileExists(atPath: skills.path))
        #expect(!files.fileExists(atPath: bin.path))
        #expect(!files.fileExists(atPath: theirs.appending(path: "SKILL.md").path))
        #expect(files.fileExists(atPath: theirs.appending(path: "notes.md").path))
        #expect(try String(contentsOf: home.appending(path: "gone.md"), encoding: .utf8) == "keep")
        #expect(
            Set(left) == [
                theirs.path, elsewhere.appending(path: "computer").path, home.appending(path: "gone.md").path,
            ])
    }

    @Test func unregistersOnlyOurOwnBrowserNativeManifests() throws {
        let files = FileManager.default
        let home = files.temporaryDirectory.appending(path: "cu-manifest-removal-\(UUID().uuidString.prefix(8))")
        defer { try? files.removeItem(at: home) }
        let chromeDir = home.appending(path: "Library/Application Support/Google/Chrome", directoryHint: .isDirectory)
        let braveDir = home.appending(
            path: "Library/Application Support/BraveSoftware/Brave-Browser", directoryHint: .isDirectory)
        try files.createDirectory(at: chromeDir, withIntermediateDirectories: true)
        try files.createDirectory(at: braveDir, withIntermediateDirectories: true)

        let bridge = home.appending(path: "front-desk-browser-bridge")
        try Data("#!/bin/sh\n".utf8).write(to: bridge)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bridge.path)

        let dev = home.appending(path: "dev-bridge")
        try files.copyItem(at: bridge, to: dev)
        #expect(BrowserManifests.register(bridgeExecutable: dev, development: true, home: home).count == 2)
        let registered = BrowserManifests.register(bridgeExecutable: bridge, development: false, home: home)
        #expect(Set(registered) == ["Chrome", "Brave"])

        #expect(BrowserManifests.register(bridgeExecutable: dev, development: true, home: home).isEmpty)
        let chromeManifest = chromeDir.appending(
            path: "NativeMessagingHosts/com.usealmanac.frontdesk.browser.json")
        _ = BrowserManifests.unregister(bridgeExecutable: dev, home: home)
        #expect(files.fileExists(atPath: chromeManifest.path))

        // Point Brave's manifest at a different app copy: unregister must leave it alone.
        let braveManifest = braveDir.appending(
            path: "NativeMessagingHosts/com.usealmanac.frontdesk.browser.json")
        let other = Data(
            """
            {"allowed_origins":[],"description":"Other","name":"com.usealmanac.frontdesk.browser","path":"/Other/bridge","type":"stdio"}
            """.utf8)
        try other.write(to: braveManifest)

        let left = BrowserManifests.unregister(bridgeExecutable: bridge, home: home)
        #expect(left.isEmpty)
        #expect(!files.fileExists(atPath: chromeManifest.path))
        #expect(files.fileExists(atPath: braveManifest.path))
    }
}
