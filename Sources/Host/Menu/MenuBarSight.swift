// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit

/// Whether the user can actually see the menu bar item. A full menu bar does not tell the app:
/// macOS keeps the item's window, moves it where the notch covers it or leaves it off the bar,
/// and marks it not visible. So the item counts as seen only when macOS says it is visible, it
/// sits on a display, and, on a display with a notch, it lies in the menu bar beside the notch.
enum MenuBarSight {
    struct Screen: Equatable {
        let frame: NSRect
        /// The menu bar's free areas either side of the notch, in screen coordinates; nil without one.
        let left: NSRect?
        let right: NSRect?

        @MainActor
        init(_ screen: NSScreen) {
            frame = screen.frame
            left = screen.auxiliaryTopLeftArea.map { Self.global($0, in: screen.frame) }
            right = screen.auxiliaryTopRightArea.map { Self.global($0, in: screen.frame) }
        }

        init(frame: NSRect, left: NSRect?, right: NSRect?) {
            self.frame = frame
            self.left = left
            self.right = right
        }

        var hasNotch: Bool { left != nil && right != nil }

        /// AppKit gives these areas relative to the display on some versions and in global
        /// coordinates on others; an area outside the display is relative.
        private static func global(_ area: NSRect, in frame: NSRect) -> NSRect {
            frame.intersects(area) ? area : area.offsetBy(dx: frame.minX, dy: frame.minY)
        }
    }

    static func isSeen(_ item: NSRect, visible: Bool, screens: [Screen]) -> Bool {
        guard visible, item.width > 0, item.height > 0,
            let screen = screens.first(where: { $0.frame.contains(NSPoint(x: item.midX, y: item.midY)) })
        else { return false }
        guard let left = screen.left, let right = screen.right else { return true }
        let inside = item.insetBy(dx: 1, dy: 1)
        return left.insetBy(dx: 0, dy: -4).contains(inside) || right.insetBy(dx: 0, dy: -4).contains(inside)
    }
}
