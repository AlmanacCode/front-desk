// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit

// Record only trial-app activations. An owner switching between unrelated apps
// is normal, and neither their window titles nor their identities are needed.
let targets = ["com.apple.Preview", "com.apple.TextEdit"]
let workspace = NSWorkspace.shared
let observer = workspace.notificationCenter.addObserver(
    forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
) { event in
    guard let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
        let bundle = app.bundleIdentifier, targets.contains(bundle)
    else { return }
    print(Date().timeIntervalSince1970, bundle)
    fflush(stdout)
}
if let front = workspace.frontmostApplication?.bundleIdentifier, targets.contains(front) { exit(2) }
print("ready")
fflush(stdout)
RunLoop.main.run()
