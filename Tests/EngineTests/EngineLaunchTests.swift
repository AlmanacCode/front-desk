// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Engine

struct EngineLaunchTests {
    private let launch = EngineLaunch(
        executable: URL(filePath: "/Applications/Front Desk.app/Contents/MacOS/computer-use-engine"),
        hostBundleID: "com.usealmanac.computeruse",
        hostPID: 4242,
        home: URL(filePath: "/Users/u/Library/Application Support/com.usealmanac.computeruse/engine"),
        userApplications: URL(filePath: "/Users/u/Applications"),
        hostEnvironment: [
            "PATH": "/usr/bin:/bin",
            "LANG": "en_GB.UTF-8",
            "DYLD_INSERT_LIBRARIES": "/tmp/evil.dylib",
            "CUA_DRIVER_RS_TELEMETRY_ENABLED": "1",
            "SSH_AUTH_SOCK": "/private/tmp/agent",
        ])

    private let home = "/Users/u/Library/Application Support/com.usealmanac.computeruse/engine"

    @Test func runsAnEmbeddedDaemonForTheCursorAndAProxyToIt() {
        #expect(
            launch.arguments(.daemon) == [
                "serve", "--embedded", "--socket", "\(home)/e.sock", "--host-bundle-id", "com.usealmanac.computeruse",
                "--no-permissions-gate", "--no-automation-prompts",
            ])
        #expect(launch.arguments(.proxy) == ["mcp", "--embedded", "--socket", "\(home)/e.sock"])
        #expect(launch.environment(.proxy)["CUA_DRIVER_EMBEDDED"] == "1")
        #expect(launch.environment(.daemon)["CUA_DRIVER_PARENT_LIVENESS_STDIN"] == "1")
        #expect(launch.environment(.proxy)["CUA_DRIVER_PARENT_LIVENESS_STDIN"] == nil)
        #expect(
            launch.environment(.daemon)["CUA_DRIVER_CURSOR_THEME_DIR"]
                == "/Applications/Front Desk.app/Contents/Resources/cursors")
    }

    @Test func theDaemonServesOnlyTheHostAndItsProxy() {
        #expect(launch.environment(.daemon)["CUA_DRIVER_HOST_PEERS_ONLY"] == "1")
        #expect(launch.environment(.daemon)["CUA_DRIVER_EMBEDDED_HOST_PID"] == "4242")
        #expect(launch.environment(.proxy)["CUA_DRIVER_HOST_PEERS_ONLY"] == nil)
    }

    @Test func cursorDefaultsKeepExistingPrivatePreferences() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let isolated = EngineLaunch(
            executable: launch.executable, hostBundleID: launch.hostBundleID, hostPID: launch.hostPID,
            home: folder, userApplications: folder.appending(path: "apps"), hostEnvironment: [:])
        let config = folder.appending(path: ".cua-driver/config.json")
        try FileManager.default.createDirectory(
            at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"cursor":{"rotate":"off"},"other":true}"#.utf8).write(to: config)
        isolated.prepareCursorPreferences()
        let settings = try WireCoding.decode(JSONValue.self, from: Data(contentsOf: config))
        #expect(settings["cursor"] == .object(["float": .bool(false), "rotate": .string("off"), "halo": .bool(false)]))
        #expect(settings["other"] == .bool(true))
    }

    @Test func theSocketFitsSunPathUnderALongHome() {
        #expect(launch.socket.path(percentEncoded: false).utf8.count < 104)
    }

    @Test func deniesEveryToolButTheOnesTheHostCalls() {
        #expect(launch.environment(.proxy)["CUA_DRIVER_MANAGED_POLICY_FILE"] == "\(home)/policy.yaml")
        #expect(launch.policy.hasPrefix("allow:\n  tools:\n    - check_permissions\n"))
        #expect(!launch.policy.contains("run_steps"))
        #expect(!launch.policy.contains("kill_app"))
        #expect(launch.policy.contains("    - select_text\n"))
    }

    @Test func typesWithKeysAndMarksItsEvents() {
        #expect(launch.environment(.proxy)["CUA_DRIVER_TYPE_TEXT_KEYS_ONLY"] == "1")
        #expect(launch.environment(.proxy)["CUA_DRIVER_EVENT_MARKER"] == String(EngineLaunch.eventMarker))
    }

    @Test func passesOnlyAllowedHostVariables() {
        let environment = launch.environment(.proxy)
        #expect(environment["PATH"] == "/usr/bin:/bin")
        #expect(environment["LANG"] == "en_GB.UTF-8")
        #expect(environment["DYLD_INSERT_LIBRARIES"] == nil)
        #expect(environment["SSH_AUTH_SOCK"] == nil)
    }

    @Test func turnsOffTelemetryUpdatesDisplayAwakeAndScripts() {
        let environment = launch.environment(.proxy)
        #expect(environment["CUA_DRIVER_RS_TELEMETRY_ENABLED"] == "0")
        #expect(environment["CUA_TELEMETRY"] == "0")
        #expect(environment["DO_NOT_TRACK"] == "1")
        #expect(environment["CUA_DRIVER_RS_UPDATE_CHECK"] == "0")
        #expect(environment["CUA_DRIVER_KEEP_DISPLAY_AWAKE"] == "0")
        #expect(environment["CUA_DRIVER_DISABLE_RUN_SCRIPT"] == "1")
        #expect(environment["CUA_DRIVER_PERMISSION_MODE"] == "standard")
    }

    @Test func bindsToTheHostAndKeepsItsFilesInTheHostsFolder() {
        let environment = launch.environment(.proxy)
        let home = "/Users/u/Library/Application Support/com.usealmanac.computeruse/engine"
        #expect(environment["CUA_DRIVER_EMBEDDED_HOST_PID"] == "4242")
        #expect(environment["CUA_DRIVER_RS_HOME"] == home)
        #expect(environment["HOME"] == home)
    }

    @Test func privateHomeSeesChangesToTheSystemCaptureRecord() throws {
        guard #available(macOS 15, *) else { return }
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let privateHome = folder.appending(path: "private")
        let userHome = folder.appending(path: "user")
        let isolated = EngineLaunch(
            executable: launch.executable, hostBundleID: launch.hostBundleID, hostPID: launch.hostPID,
            home: privateHome, userApplications: userHome.appending(path: "Applications"), hostEnvironment: [:])
        try EngineProcess.prepareHome(for: isolated, userHome: userHome)
        try EngineProcess.prepareHome(for: isolated, userHome: userHome)
        let path = "Library/Group Containers/group.com.apple.replayd/ScreenCaptureApprovals.plist"
        let record = userHome.appending(path: path)
        let visible = privateHome.appending(path: path)
        #expect(!files.fileExists(atPath: visible.path))
        try files.createDirectory(at: record.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("first".utf8).write(to: record)
        #expect(try Data(contentsOf: visible) == Data("first".utf8))
        try Data("replacement".utf8).write(to: record, options: .atomic)
        #expect(try Data(contentsOf: visible) == Data("replacement".utf8))
        try files.removeItem(at: record)
        #expect(!files.fileExists(atPath: visible.path))
        try files.removeItem(at: visible)
        let existing = Data("existing".utf8)
        try existing.write(to: visible)
        #expect(throws: (any Error).self) { try EngineProcess.prepareHome(for: isolated, userHome: userHome) }
        #expect(try Data(contentsOf: visible) == existing)
        #expect(!files.fileExists(atPath: record.path))
    }

    /// The child's home is its own folder, so its `~/Applications` is empty unless it links to the
    /// user's. Live, an app in the user's Applications folder was "not installed" until it ran.
    @Test func theChildsApplicationsFolderIsTheUsers() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "engine-link-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let home = root.appending(path: "engine")
        let mine = root.appending(path: "Applications")
        try files.createDirectory(at: home, withIntermediateDirectories: true)
        try files.createDirectory(at: mine.appending(path: "Game.app"), withIntermediateDirectories: true)
        let launch = EngineLaunch(
            executable: URL(filePath: "/x"), hostBundleID: "b", hostPID: 1, home: home, userApplications: mine,
            hostEnvironment: [:])
        try launch.linkUserApplications()
        let link = home.appending(path: "Applications").path(percentEncoded: false)
        #expect(try files.destinationOfSymbolicLink(atPath: link) == mine.path(percentEncoded: false))
        #expect(try files.contentsOfDirectory(atPath: link) == ["Game.app"])
        // Again, and after the user's folder moved: one link, to the current folder.
        try launch.linkUserApplications()
        let moved = EngineLaunch(
            executable: URL(filePath: "/x"), hostBundleID: "b", hostPID: 1, home: home,
            userApplications: root.appending(path: "Elsewhere"), hostEnvironment: [:])
        try moved.linkUserApplications()
        #expect(
            try files.destinationOfSymbolicLink(atPath: link)
                == root.appending(path: "Elsewhere").path(percentEncoded: false))
        #expect(files.fileExists(atPath: mine.appending(path: "Game.app").path(percentEncoded: false)))
    }
}
