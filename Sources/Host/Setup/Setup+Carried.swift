// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// A copy carried by another app has no onboarding of its own: that app walks the person through the
/// switches and connects their agents. Setup still says what the switches allow, and its window opens
/// only to connect a browser from Settings.
extension Setup {
    /// Whether the menu offers to resume setup.
    var isUnfinished: Bool { !isCarried && !isFinished }

    /// Asking first puts the app's row in the list the pane shows.
    func openSwitch(_ permission: Permission) {
        SystemSettings.ask(permission)
        SystemSettings.open(permission)
    }
}
