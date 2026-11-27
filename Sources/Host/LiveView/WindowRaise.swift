// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import ApplicationServices
import Core

/// Brings an agent's window in front of the user, when they click its tile: the one time the live
/// view puts a window forward, and only because the user asked.
enum WindowRaise {
    /// Out of the Dock if it was minimised, in front of its app's other windows, then the app in
    /// front. Returns whether the window was found.
    @MainActor
    static func raise(pid: Int32, number: Int) async -> Bool {
        let found = await AppReader.onQueue {
            guard let window = element(pid: pid, number: number) else { return false }
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            return true
        }
        NSRunningApplication(processIdentifier: pid)?.activate()
        return found
    }

    /// Where a window out of sight is: its app hidden, minimised into the Dock, or else on another
    /// desktop. The window server lists all three the same way, off screen.
    static func whereAway(pid: Int32, number: Int) async -> AwayPlace {
        await AppReader.onQueue {
            let hidden: Bool? = AppReader.attribute(AppReader.application(pid), kAXHiddenAttribute)
            if hidden == true { return .hidden }
            guard let window = element(pid: pid, number: number) else { return .otherDesktop }
            let minimised: Bool? = AppReader.attribute(window, kAXMinimizedAttribute)
            return minimised == true ? .dock : .otherDesktop
        }
    }

    private static func element(pid: Int32, number: Int) -> AXUIElement? {
        guard let windowNumber = AppReader.windowNumber,
            let windows: [AXUIElement] = AppReader.attribute(AppReader.application(pid), kAXWindowsAttribute)
        else { return nil }
        return windows.first { window in
            var id: CGWindowID = 0
            return windowNumber(window, &id) == .success && Int(id) == number
        }
    }
}
