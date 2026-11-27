// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit

/// The window one tile lives in: borderless, floating above ordinary windows on every desktop,
/// and never the key or main window, so a click on a tile never takes the keyboard from the app
/// the user is in.
@MainActor
final class TilePanel: NSPanel {
    init(frame: CGRect) {
        super.init(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .floating
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        sharingType = Self.sharing
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Kept out of every screenshot and screen capture, the agents' own included: an agent looking
    /// at an app must never see the live view lying over it. A development build can let them in
    /// (`defaults write com.usealmanac.computeruse.dev LiveViewInScreenshots -bool true`) so the
    /// tiles themselves can be captured while they are being designed.
    private static var sharing: NSWindow.SharingType {
        let development = Bundle.main.bundleIdentifier?.hasSuffix(".dev") == true
        return development && UserDefaults.standard.bool(forKey: "LiveViewInScreenshots") ? .readOnly : .none
    }
}
