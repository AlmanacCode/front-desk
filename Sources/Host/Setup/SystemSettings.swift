// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import ApplicationServices
import Core
import CoreGraphics
import Wire

/// What setup knows about System Settings and macOS's own prompts, read from the window list
/// (owners and frames only, which need no switch), and how it asks for each switch.
enum SystemSettings {
    static let bundleID = "com.apple.systempreferences"
    /// The process that draws macOS's "would like to control this computer" and "would like to
    /// record this computer's screen" prompts.
    static let promptOwner = "com.apple.accessibility.universalAccessAuthWarn"

    /// Shows macOS's own request for `permission`. The first request adds the app's row to the
    /// list and shows a prompt; later ones only make sure the row is there.
    static func ask(_ permission: Permission) {
        switch permission {
        case .accessibility:
            // The key's value; the imported `kAXTrustedCheckOptionPrompt` global is not
            // concurrency-safe in Swift 6.
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
        }
    }

    /// Opens the pane that holds `permission`'s list.
    static func open(_ permission: Permission) {
        let anchor =
            switch permission {
            case .accessibility: "Privacy_Accessibility"
            case .screenRecording: "Privacy_ScreenCapture"
            }
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else { return }
        NSWorkspace.shared.open(url)
    }

    /// The pane's name as macOS shows it, for the one place setup names it: help when the row
    /// cannot be found.
    static func paneName(_ permission: Permission) -> String {
        switch permission {
        case .accessibility: "Accessibility"
        case .screenRecording: "Screen & System Audio Recording"
        }
    }

    /// The System Settings window on screen, in AppKit screen coordinates, or nil when it is
    /// closed, minimised or tucked into Stage Manager's strip.
    static func windowFrame() -> NSRect? {
        largestWindow(ownedBy: bundleID, minimumWidth: 300)
    }

    /// Whether one of macOS's switch prompts is on screen.
    static func promptShowing() -> Bool {
        largestWindow(ownedBy: promptOwner, minimumWidth: 200) != nil
    }

    private static func largestWindow(ownedBy bundleID: String, minimumWidth: CGFloat) -> NSRect? {
        let owners = Set(
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier))
        guard !owners.isEmpty,
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[CFString: Any]]
        else { return nil }
        let frames = windows.compactMap { window -> CGRect? in
            guard let pid = window[kCGWindowOwnerPID] as? pid_t, owners.contains(pid),
                window[kCGWindowLayer] as? Int == 0,
                let bounds = window[kCGWindowBounds] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: bounds), frame.width >= minimumWidth
            else { return nil }
            return frame
        }
        guard let largest = frames.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
        return appKitFrame(largest)
    }

    /// Window-list frames start at the top left of the main display; AppKit's at its bottom left.
    static func appKitFrame(_ frame: CGRect) -> NSRect {
        let mainHeight = NSScreen.screens.first?.frame.height ?? frame.maxY
        return NSRect(x: frame.minX, y: mainHeight - frame.maxY, width: frame.width, height: frame.height)
    }
}

/// Whether this app may see the screen, read by a new process. macOS may keep a running process's
/// old answer until it restarts, so the host asks a fresh copy of itself.
enum ScreenRecordingCheck {
    static func fresh() async -> Bool {
        guard let executable = Bundle.main.executableURL else { return false }
        let check = Process()
        check.executableURL = executable
        check.arguments = [SetupLaunch.screenCheckArgument]
        return await withCheckedContinuation { continuation in
            check.terminationHandler = { process in continuation.resume(returning: process.terminationStatus == 0) }
            do {
                try check.run()
            } catch {
                Log.setup.error("Could not check the screen switch: \(error, privacy: .public)")
                continuation.resume(returning: false)
            }
        }
    }
}
