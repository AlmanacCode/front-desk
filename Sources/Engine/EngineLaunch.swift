// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
public import Foundation
import Wire
import os

/// How the host starts cua-driver: as two direct children in embedded mode, so macOS attributes
/// them to the host and the user's switches for Front Desk cover them. The daemon (`serve`)
/// runs the tools and draws the agent cursor, which needs a long-lived process with AppKit; the
/// proxy (`mcp`) relays MCP between the host's pipes and the daemon's socket.
///
/// The daemon's socket sits in the host's own folder, mode 0600 inside 0700. File mode alone would
/// let any process of the same user that finds it attach a proxy and act without Stop or kept-out
/// apps, so the daemon serves only its parent (the host) and the host's own children (the proxy):
/// a proxy started from anywhere else is disconnected before its first request (engine patch
/// 0009). The binary itself starts only as the host's child (patch 0014): run any other way, macOS
/// would charge it to this app, switches included. The policy file still limits every peer to the
/// tools listed here.
public struct EngineLaunch: Sendable, Equatable {
    public let executable: URL
    public let hostBundleID: String
    public let hostPID: Int32
    /// The child's home and data folder, inside the host's own support folder, so it never shares
    /// settings with a standalone cua-driver install and writes nothing into the user's home.
    public let home: URL
    /// The user's own Applications folder. The child lists `~/Applications` among the installed
    /// apps, and its `~` is `home`, so a link there stands in for the user's folder.
    public let userApplications: URL
    /// The host's own environment, from which only `inheritedVariables` pass through.
    public let hostEnvironment: [String: String]

    public init(
        executable: URL,
        hostBundleID: String,
        hostPID: Int32,
        home: URL,
        userApplications: URL,
        hostEnvironment: [String: String]
    ) {
        self.executable = executable
        self.hostBundleID = hostBundleID
        self.hostPID = hostPID
        self.home = home
        self.userApplications = userApplications
        self.hostEnvironment = hostEnvironment
    }

    /// Where the child finds the user's Applications folder.
    var applicationsLink: URL { home.appending(path: "Applications") }

    /// Points the child's `~/Applications` at the user's. Without it, an app installed only for
    /// this user (a web app, a game, a per-user install) is "not installed" until it is running,
    /// so `app` cannot open it. The child only lists the folder; nothing is written through it.
    func linkUserApplications(_ files: FileManager = .default) throws {
        let link = applicationsLink.path(percentEncoded: false)
        let target = userApplications.path(percentEncoded: false)
        do {
            guard try files.destinationOfSymbolicLink(atPath: link) != target else { return }
            try files.removeItem(atPath: link)
        } catch CocoaError.fileReadNoSuchFile {
            // No link yet.
        }
        try files.createSymbolicLink(atPath: link, withDestinationPath: target)
    }

    /// The daemon's socket: short, so it fits `sun_path` under any home folder that fits the host's.
    public var socket: URL { home.appending(path: "e.sock") }

    /// The tools the host calls. The policy file denies every other tool, and `tools/list` shows
    /// only these.
    public var policyFile: URL { home.appending(path: "policy.yaml") }

    /// Park exactly on the hotspot at rest so the overlay can stop producing animation frames.
    func prepareCursorPreferences() {
        let folder = home.appending(path: ".cua-driver")
        let config = folder.appending(path: "config.json")
        let files = FileManager.default
        do {
            var settings: [String: JSONValue] = [:]
            if files.fileExists(atPath: config.path) {
                settings = try WireCoding.decode([String: JSONValue].self, from: Data(contentsOf: config))
            }
            guard case .object(let existing) = settings["cursor"] ?? .object([:]) else { return }
            let defaults: [String: JSONValue] = [
                "float": .bool(false), "rotate": .string("lean"), "halo": .bool(false),
            ]
            let cursor = existing.merging(defaults) { preference, _ in preference }
            guard cursor != existing else { return }
            settings["cursor"] = .object(cursor)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try WireCoding.encodeLine(settings).write(to: config, options: .atomic)
        } catch {
            Log.engine.error("Could not prepare cursor preferences: \(String(describing: error), privacy: .private)")
        }
    }

    public enum Role: String, Sendable {
        case daemon
        case proxy
    }

    public func arguments(_ role: Role) -> [String] {
        let path = socket.path(percentEncoded: false)
        switch role {
        case .daemon:
            return [
                "serve", "--embedded", "--socket", path, "--host-bundle-id", hostBundleID, "--no-permissions-gate",
                "--no-automation-prompts",
            ]
        case .proxy:
            return ["mcp", "--embedded", "--socket", path]
        }
    }

    /// The children start from an empty environment plus these values, never the host's whole
    /// environment. The daemon also watches its stdin, a pipe only the host holds: when the host
    /// exits, even by SIGKILL, the pipe closes and the daemon ends instead of serving its socket on.
    /// It serves only the host and the host's direct children, and refuses to start if its parent
    /// is not `hostPID`.
    public func environment(_ role: Role) -> [String: String] {
        var environment = shared
        if role == .daemon {
            // Load our signed artwork from the bundle for every session, including after relaunch.
            let contents = executable.deletingLastPathComponent().deletingLastPathComponent()
            environment["CUA_DRIVER_CURSOR_THEME_DIR"] = contents.appending(path: "Resources/cursors")
                .path(percentEncoded: false)
            environment["CUA_DRIVER_PARENT_LIVENESS_STDIN"] = "1"
            environment["CUA_DRIVER_HOST_PEERS_ONLY"] = "1"
            if Log.timingEnabled { environment["FRONT_DESK_TIMING"] = "1" }
        }
        return environment
    }

    private var shared: [String: String] {
        var environment = hostEnvironment.filter { Self.inheritedVariables.contains($0.key) }
        environment.merge(
            [
                // Upstream sends usage telemetry by default; Front Desk sends nothing about the user.
                "CUA_DRIVER_RS_TELEMETRY_ENABLED": "0",
                "CUA_TELEMETRY": "0",
                "DO_NOT_TRACK": "1",
                // Updates come only with a new Front Desk build.
                "CUA_DRIVER_RS_UPDATE_CHECK": "0",
                // Otherwise it holds a display assertion under its own name for minutes after each
                // call; the host keeps the display awake under its own name while a session holds
                // an app (`KeepAwake`).
                "CUA_DRIVER_KEEP_DISPLAY_AWAKE": "0",
                // Its scripts would call it directly, past Stop, the user's turn and kept-out apps.
                "CUA_DRIVER_DISABLE_RUN_SCRIPT": "1",
                // Promptless routine automation; authorization comes only from the environment.
                "CUA_DRIVER_PERMISSION_MODE": "standard",
                "CUA_DRIVER_MCP_ENVELOPES": "1",
                "CUA_DRIVER_EMBEDDED": "1",
                "CUA_DRIVER_EMBEDDED_HOST_PID": String(hostPID),
                "CUA_DRIVER_MANAGED_POLICY_FILE": policyFile.path(percentEncoded: false),
                // `type` sends key presses, so autocomplete, search-as-you-type and Return-to-send react.
                "CUA_DRIVER_TYPE_TEXT_KEYS_ONLY": "1",
                // Every event the child posts carries this, so the activity tap never takes the
                // agent's input for the user's.
                "CUA_DRIVER_EVENT_MARKER": String(Self.eventMarker),
                "CUA_DRIVER_RS_HOME": home.path(percentEncoded: false),
                "HOME": home.path(percentEncoded: false),
            ],
            uniquingKeysWith: { _, ours in ours })
        return environment
    }

    /// The policy file's text: deny everything but `allowedTools`.
    public var policy: String {
        "allow:\n  tools:\n" + Self.allowedTools.map { "    - \($0)\n" }.joined()
    }

    /// Every tool the adapter calls, and no other. Not `launch_app`: the host opens apps itself, so
    /// nothing reaches the engine's launch and its put-the-previous-app-back guards.
    public static let allowedTools = [
        "check_permissions", "health_report", "list_apps", "list_windows", "get_window_state",
        "click", "double_click", "right_click", "drag", "scroll", "set_value", "type_text", "press_key", "hotkey",
        "invoke_menu", "select_text", "start_session", "end_session", "bring_to_front",
    ]

    /// The value of event field 42 (`kCGEventSourceUserData`) on everything the child posts.
    public static let eventMarker: Int64 = 0x4355_454E_4749_4E45

    /// The child's file name inside `Contents/MacOS`, where its capture-consent check finds the
    /// app bundle it belongs to. Named for the product, so Activity Monitor shows our name.
    public static let executableName = "computer-use-engine"

    static let inheritedVariables: Set<String> = ["PATH", "USER", "LANG", "TMPDIR"]
}
