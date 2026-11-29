// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit

/// Tells an element of a view another process draws from the app's own. A sandboxed app's Open
/// and Save panels, and other view services, are drawn by a process of their own inside the app's
/// sheet. Making such a window key in the background makes that process a text-input client, and
/// the window server gives it the Mac's keyboard while the person's app stays in front.
enum RemotePanel {
    /// Only an AppKit panel hosted for this app can supply pixels for its window.
    static func drawingProcesses(for pid: Int32) -> Set<Int32> {
        let apps = NSRunningApplication.runningApplications(
            withBundleIdentifier: "com.apple.appkit.xpc.openAndSavePanelService")
        return Set(
            apps.compactMap { app in
                guard app.executableURL?.path.hasPrefix("/System/Library/Frameworks/AppKit.framework/") == true,
                    ProcessAncestry.responsibleProcess(app.processIdentifier) == pid
                else { return nil }
                return app.processIdentifier
            })
    }

    /// How many children of a sheet are looked at: a remote panel's host view comes first; a few
    /// more cover a sheet with an accessory row.
    static let sheetChildren = 8

    /// An element reporting another process, or one that answers a role read yet names no window
    /// and no top-level element. Menus name no window either and are not remote.
    static func isRemote(
        role: @autoclosure () -> String?, windowAbsent: @autoclosure () -> Bool,
        topLevelAbsent: @autoclosure () -> Bool, owner: Int32?, of pid: Int32
    ) -> Bool {
        if let owner, owner != pid { return true }
        // Most focused elements identify their own window. Ask for the other AX attributes
        // only when they can distinguish a remote view from a menu.
        guard windowAbsent(), let role = role(), !role.isEmpty else { return false }
        let menus: Set<String> = ["AXMenu", "AXMenuItem", "AXMenuBar", "AXMenuBarItem"]
        return !menus.contains(role) && topLevelAbsent()
    }
}
