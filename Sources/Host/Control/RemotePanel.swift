// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// Tells an element of a view another process draws from the app's own. A sandboxed app's Open
/// and Save panels, and other view services, are drawn by a process of their own inside the app's
/// sheet. Making such a window key in the background makes that process a text-input client, and
/// the window server gives it the Mac's keyboard while the person's app stays in front. Pure, so
/// every case is tested without a panel.
enum RemotePanel {
    /// How many children of a sheet are looked at: a remote panel's host view comes first; a few
    /// more cover a sheet with an accessory row.
    static let sheetChildren = 8

    /// An element reporting another process, or one that answers a role read yet names no window
    /// and no top-level element. Menus name no window either and are not remote.
    static func isRemote(
        role: String?, windowAbsent: Bool, topLevelAbsent: Bool, owner: Int32?, of pid: Int32
    ) -> Bool {
        if let owner, owner != pid { return true }
        guard let role, !role.isEmpty else { return false }
        let menus: Set<String> = ["AXMenu", "AXMenuItem", "AXMenuBar", "AXMenuBarItem"]
        return !menus.contains(role) && windowAbsent && topLevelAbsent
    }
}
