// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import SwiftUI

/// Setup's one window: paper, no title, the size of a postcard laid flat. It comes forward and
/// takes the keyboard only when the user opened the app or is in the middle of setup.
@MainActor
final class SetupWindow: NSObject, NSWindowDelegate {
    static let size = NSSize(width: 680, height: 460)
    /// Watch it work's window: just room for its words and the live picture, and still larger than
    /// the postcard, so it hides the postcard completely when it slides over it.
    static let watchSize = NSSize(width: 600, height: 400)
    static let postcardSize = NSSize(width: 460, height: 300)
    /// The gap between the postcard and setup's window while both show.
    private static let gap: CGFloat = 28
    /// The least space kept between the pair and the edges of a display too narrow for both.
    private static let margin: CGFloat = 16

    private let window: NSWindow
    /// Where the postcard is while the practice runs.
    private var postcard: NSRect?
    private let closed: @MainActor () -> Void

    init(setup: Setup, closed: @escaping @MainActor () -> Void) {
        self.closed = closed
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.title = setup.appName
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return dark ? NSColor(hex: 0x161514) : NSColor(hex: 0xFBFAF7)
        }
        let content = NSHostingView(rootView: SetupView(setup: setup))
        // The window sets the size, so Watch it work can shrink it; the content fills whatever it is.
        content.sizingOptions = []
        window.contentView = content
        window.delegate = self
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    }

    var isVisible: Bool { window.isVisible }

    var number: Int { window.windowNumber }

    var frame: NSRect { window.frame }

    /// Place a deliberate open at the pointer, including when an existing window was on another display.
    func present() {
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        if let screen {
            let area = screen.visibleFrame
            let width = min(window.frame.width, area.width)
            let height = min(window.frame.height, area.height)
            window.setFrame(
                NSRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height),
                display: true)
        }
        NSApplication.shared.unhide(nil)
        NSApplication.shared.activate()
        window.makeKeyAndOrderFront(nil)
        let id = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        Log.setup.notice(
            "Setup displayed screen=\(id.map { $0.stringValue } ?? "unknown") frame=\(NSStringFromRect(self.frame), privacy: .public) key=\(self.window.isKeyWindow)"
        )
    }

    func close() {
        window.close()
    }

    /// Shrinks the window to Watch it work's size and moves it right so the postcard fits to its
    /// left, both centred as one group on the window's display, and returns where the postcard
    /// goes. It always finds a place: on a display too narrow for both side by side, the postcard
    /// keeps the left edge and the window the right, overlapping a little.
    func makeRoomForPostcard() -> NSRect {
        let area = (window.screen ?? NSScreen.main)?.visibleFrame ?? window.frame
        let room = Self.watchLayout(in: area)
        postcard = room.postcard
        animate(to: room.window, duration: 0.45)
        return room.postcard
    }

    /// Where the postcard goes on `screen` without a window to make room beside.
    static func postcardFrame(on screen: NSScreen?) -> NSRect {
        let area = screen?.visibleFrame ?? NSRect(origin: .zero, size: NSSize(width: 1_280, height: 800))
        return watchLayout(in: area).postcard
    }

    /// The postcard and the Watch window side by side in `area`, centred together.
    static func watchLayout(in area: NSRect) -> (window: NSRect, postcard: NSRect) {
        let total = postcardSize.width + gap + watchSize.width
        let left: CGFloat
        let windowLeft: CGFloat
        if total + 2 * margin <= area.width {
            left = area.midX - total / 2
            windowLeft = left + postcardSize.width + gap
        } else {
            left = area.minX + margin
            windowLeft = max(area.minX + margin, area.maxX - margin - watchSize.width)
        }
        let window = NSRect(
            x: windowLeft, y: area.midY - watchSize.height / 2, width: watchSize.width, height: watchSize.height)
        let postcard = NSRect(
            x: left, y: area.midY - postcardSize.height / 2, width: postcardSize.width,
            height: postcardSize.height)
        return (window, postcard)
    }

    /// Slides the window over the postcard, so the practice carries on behind it.
    func cover() {
        guard let postcard else { return }
        let frame = window.frame
        let covering = NSRect(
            x: postcard.midX - frame.width / 2, y: postcard.midY - frame.height / 2, width: frame.width,
            height: frame.height)
        animate(to: covering, duration: 0.7)
    }

    /// Back to the full size, in the centre of the screen, after the practice.
    func settle() {
        guard let screen = window.screen ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        animate(
            to: NSRect(
                x: area.midX - Self.size.width / 2, y: area.midY - Self.size.height / 2, width: Self.size.width,
                height: Self.size.height), duration: 0.45)
    }

    private func animate(to frame: NSRect, duration: TimeInterval) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0 : duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrame(frame, display: true)
        }
    }

    func windowWillClose(_ notification: Notification) {
        closed()
    }
}
