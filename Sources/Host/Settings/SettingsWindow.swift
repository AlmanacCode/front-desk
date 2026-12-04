// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import SwiftUI

/// Settings: one window, one scrolling page, setup's paper and ink.
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let size = NSSize(width: 580, height: 680)

    struct Actions {
        var fix: @MainActor () -> Void = {}
        var setKeptOut: @MainActor (_ listingID: String, _ keptOut: Bool) -> Void = { _, _ in }
        var addApp: @MainActor () -> Void = {}
        var removeApp: @MainActor (_ bundleID: String) -> Void = { _ in }
        var copyReport: @MainActor () -> Void = {}
        /// The person turned on notifications for asks: macOS asks them once.
        var allowNotifications: @MainActor () -> Void = {}
        /// Controls the on-demand Shadow Display for launching Chromium/Electron desktop apps.
        var setShadowDisplay: @MainActor (_ enabled: Bool) -> Void = { _ in }
        var tearDownShadowDisplay: @MainActor () -> Void = {}
        var isShadowDisplayActive: @MainActor () -> Bool = { false }
        /// Whether this build checks for updates (development builds have no appcast).
        var canCheckForUpdates: @MainActor () -> Bool = { false }
        var checkForUpdates: @MainActor () -> Void = {}
        /// Removes Front Desk and returns what stayed.
        var remove: @MainActor () -> [String] = { [] }
        var quit: @MainActor () -> Void = {}
    }

    private let model: HostModel
    private let setup: Setup
    private let actions: Actions
    private var window: NSWindow?

    init(model: HostModel, setup: Setup, actions: Actions) {
        self.model = model
        self.setup = setup
        self.actions = actions
    }

    /// Shows Settings. From the menu or Finder the user asked for it, so it takes the keyboard.
    func show(activate: Bool = true) {
        let window = self.window ?? makeWindow()
        self.window = window
        if activate {
            NSApplication.shared.activate()
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderFrontRegardless()
        }
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "\(setup.appName) Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(hex: 0x161514) : NSColor(hex: 0xFBFAF7)
        }
        let content = NSHostingView(rootView: SettingsView(model: model, setup: setup, actions: actions))
        content.sizingOptions = []
        window.contentView = content
        window.delegate = self
        window.center()
        return window
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}
