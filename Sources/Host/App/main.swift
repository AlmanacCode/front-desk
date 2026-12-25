// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import Darwin
import Wire

// A write to a child or client that has gone away must fail with EPIPE, not kill the host.
// Sockets also get SO_NOSIGPIPE, but that does not cover the child's pipes.
signal(SIGPIPE, SIG_IGN)

// No app startup, prompts or agent files on the fresh process path.
if let check = CommandLine.arguments.firstIndex(of: PermissionProbe.argument),
    let value = CommandLine.arguments.dropFirst(check + 1).first,
    let permission = Permission(rawValue: value)
{
    let granted = Permissions.live(permission)
    Log.setup.info("Permission check \(permission.rawValue, privacy: .public) granted=\(granted)")
    FileHandle.standardOutput.write(Data((granted ? "granted\n" : "denied\n").utf8))
    exit(granted ? 0 : 1)
}

guard let bundleID = Bundle.main.bundleIdentifier else {
    FileHandle.standardError.write(
        Data("\(Product.name) runs from its app bundle; build it with scripts/build-app.\n".utf8))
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
