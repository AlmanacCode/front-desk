// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing

@testable import Engine

struct EngineLaunchTests {
    private let launch = EngineLaunch(
        executable: URL(filePath: "/Applications/Front Desk.app/Contents/MacOS/computer-use-engine"),
        hostBundleID: "com.usealmanac.computeruse",
        hostPID: 4242,
        home: URL(filePath: "/Users/u/Library/Application Support/com.usealmanac.computeruse/engine"),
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
    }

    @Test func theDaemonServesOnlyTheHostAndItsProxy() {
        #expect(launch.environment(.daemon)["CUA_DRIVER_HOST_PEERS_ONLY"] == "1")
        #expect(launch.environment(.daemon)["CUA_DRIVER_EMBEDDED_HOST_PID"] == "4242")
        #expect(launch.environment(.proxy)["CUA_DRIVER_HOST_PEERS_ONLY"] == nil)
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
}
