// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Carbon
import Wire

/// Why this copy of the host started. Setup takes the keyboard only when the user opened the app
/// (`SetupFocus`); otherwise it shows without taking it while the user is active.
enum SetupLaunch: Equatable {
    /// The user opened the app (Finder, Spotlight, the Dock).
    case user
    /// An agent's `computer` command started the app in the background.
    case agent
    /// macOS opened it at login.
    case login
    /// Setup relaunched the app so the screen switch applies. Setup's own step, not the user's
    /// click: the user may be typing elsewhere by then.
    case resume

    /// Passed by setup when it reopens the app itself.
    static let resumeArgument = "--resume-setup"
    /// Runs the host only to report whether this app may see the screen, then exits. A new process
    /// reads the switch fresh; a running one may keep the old answer until it restarts.
    static let screenCheckArgument = "--screen-recording-check"

    /// Read in `applicationWillFinishLaunching`, while the event that opened the app is current.
    static func current(arguments: [String] = CommandLine.arguments) -> SetupLaunch {
        if arguments.contains(resumeArgument) { return .resume }
        if arguments.contains(LaunchArgument.forAgent) { return .agent }
        let event = NSAppleEventManager.shared().currentAppleEvent
        if event?.eventID == AEEventID(kAEOpenApplication),
            event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
                == OSType(keyAELaunchedAsLogInItem)
        {
            return .login
        }
        return .user
    }
}
