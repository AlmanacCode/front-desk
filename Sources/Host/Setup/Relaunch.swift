// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core

/// Opens an app again once this process has gone. Only one host runs at a time (it holds the lock
/// file), so the new copy must start after this one exits: a small shell waits for this pid, then
/// asks LaunchServices to open the app, so the new process is the user's app and not our child.
enum Relaunch {
    @MainActor
    static func now(_ app: URL, arguments: [String]) -> Bool {
        let script = """
            while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.1; done
            app="$2"; shift 2
            exec /usr/bin/open -g -n -a "$app" --args "$@"
            """
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        let path = app.path(percentEncoded: false)
        let pid = String(ProcessInfo.processInfo.processIdentifier)
        shell.arguments = ["-c", script, "relaunch", pid, path] + arguments
        do {
            try shell.run()
        } catch {
            Log.setup.error("Could not reopen \(path, privacy: .public): \(error, privacy: .public)")
            return false
        }
        // Quitting waits in a nested run loop for work on the main queue. Called from a main-actor task,
        // which already occupies that queue, it would wait forever; from the run loop it does not.
        NSApplication.shared.perform(#selector(NSApplication.terminate), with: nil, afterDelay: 0)
        return true
    }
}
