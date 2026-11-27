// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import CoreGraphics
import Darwin
import Wire

// A write to a child or client that has gone away must fail with EPIPE, not kill the host.
// Sockets also get SO_NOSIGPIPE, but that does not cover the child's pipes.
signal(SIGPIPE, SIG_IGN)

// Setup's fresh look at the screen switch: a new process reads it without a running one's old answer.
if CommandLine.arguments.contains(SetupLaunch.screenCheckArgument) {
    exit(CGPreflightScreenCaptureAccess() ? 0 : 1)
}

guard let bundleID = Bundle.main.bundleIdentifier else {
    FileHandle.standardError.write(
        Data("Front Desk runs from its app bundle; build it with scripts/build-app.\n".utf8))
    exit(EX_USAGE)
}
let paths = HostPaths(bundleID: bundleID)

let instance: SingleInstance
do {
    instance = try SingleInstance(paths: paths)
} catch SingleInstance.Failure.alreadyRunning {
    Log.ui.notice("Another copy of Front Desk is running; this copy exits")
    exit(0)
} catch {
    Log.ui.fault("Cannot start: \(error, privacy: .public)")
    exit(EX_CANTCREAT)
}

// The application exists before the host, so the Stop shortcut registers with a running app.
let application = NSApplication.shared
let host = HostApp(paths: paths, instance: instance)
application.setActivationPolicy(.accessory)
application.delegate = host
application.run()
