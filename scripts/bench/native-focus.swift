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
// Sampling doctor can miss an entire temporary key-focus change. Listen only
// for process notifications, never key events. A shared panel may belong to
// the owner, so report these observations separately from app activations.
func panelMonitor() -> CFMachPort? {
    guard CGPreflightListenEventAccess() else { return nil }
    return CGEvent.tapCreate(
        tap: .cgAnnotatedSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
        eventsOfInterest: CGEventMask(1) << 21,
        callback: { _, type, event, _ in
            let pass = Unmanaged.passUnretained(event)
            guard type.rawValue == 21 else {
                print(Date().timeIntervalSince1970, "panel-unavailable")
                fflush(stdout)
                return pass
            }
            func field(_ id: UInt32) -> Int64 {
                event.getIntegerValueField(CGEventField(rawValue: id)!)
            }
            guard field(64) == 0xf102, let pid = Int32(exactly: field(40)), pid > 0 else { return pass }
            var path = [CChar](repeating: 0, count: 4096)
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0,
                String(cString: path).hasSuffix("/ViewBridgeAuxiliary")
            else { return pass }
            print(Date().timeIntervalSince1970, field(71) > 0 ? "panel-start" : "panel-end")
            fflush(stdout)
            return pass
        }, userInfo: nil)
}

let panelTap = panelMonitor()
if let panelTap {
    CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, panelTap, 0), .commonModes)
}
print(panelTap == nil ? "ready" : "ready panels")
fflush(stdout)
RunLoop.main.run()
