// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import CoreGraphics

/// Whether the user can see a window an agent works in. The live view shows a tile only for a
/// window the user can't see.
enum WindowSight: Equatable {
    /// Most of it is on a display with nothing over it.
    case inSight
    /// Other windows, or the edges of the displays, hide most of it.
    case covered
    /// Stage Manager shows it as a small picture at the side of the screen.
    case inStrip
    /// Not on screen: its app hidden, minimised into the Dock, or on another desktop.
    case away
    /// The window no longer exists.
    case gone

    var hidden: Bool { self != .inSight && self != .gone }

    /// At least this share of the window must be in sight for it to count as seen. Below it the user
    /// sees a strip or a corner of it, not what the agent is doing.
    static let inSightShare = 0.5

    /// A window drawn smaller than this share of its own size, on both sides, is a Stage Manager
    /// picture, not the window at work.
    static let stripScale = 0.7

    /// Grid samples per side when measuring the share in sight. 24 × 24 points judge a share to
    /// within a few percent, which is all a threshold of a half needs.
    static let samplesPerSide = 24

    /// Judges the window from one window list, taken front to back.
    ///
    /// - Parameters:
    ///   - number: the window's number.
    ///   - ownSize: the window's own size, which Stage Manager's picture of it does not change.
    ///   - onScreen: every window on screen, front to back.
    ///   - exists: whether the window exists at all, on screen or not.
    ///   - displays: every display's bounds, in the same coordinates as the window list.
    ///   - ignoring: processes whose windows never hide another: Front Desk's own (the live view,
    ///     the agent cursor).
    static func of(
        _ number: Int, ownSize: CGSize?, onScreen: [ListedWindow], exists: Bool, displays: [CGRect],
        ignoring: Set<Int32>
    ) -> WindowSight {
        guard let index = onScreen.firstIndex(where: { $0.number == number }) else { return exists ? .away : .gone }
        let window = onScreen[index]
        if let ownSize, window.bounds.width < ownSize.width * stripScale,
            window.bounds.height < ownSize.height * stripScale
        {
            return .inStrip
        }
        let above = onScreen[..<index].filter { $0.hides && !ignoring.contains($0.pid) }.map(\.bounds)
        return share(of: window.bounds, inSightOf: above, displays: displays) >= inSightShare ? .inSight : .covered
    }

    /// The share of `bounds` that is on some display and under none of `above`.
    static func share(of bounds: CGRect, inSightOf above: [CGRect], displays: [CGRect]) -> Double {
        guard bounds.width > 0, bounds.height > 0 else { return 0 }
        let step = CGSize(width: bounds.width / Double(samplesPerSide), height: bounds.height / Double(samplesPerSide))
        var seen = 0
        for row in 0..<samplesPerSide {
            for column in 0..<samplesPerSide {
                let point = CGPoint(
                    x: bounds.minX + (Double(column) + 0.5) * step.width,
                    y: bounds.minY + (Double(row) + 0.5) * step.height)
                if displays.contains(where: { $0.contains(point) }), !above.contains(where: { $0.contains(point) }) {
                    seen += 1
                }
            }
        }
        return Double(seen) / Double(samplesPerSide * samplesPerSide)
    }
}

/// Where a window out of sight is, for its tile's placeholder.
enum AwayPlace: Equatable {
    /// Its app is hidden (⌘H, or opened hidden). The agent still reads it and acts on its elements.
    case hidden
    /// Minimised into the Dock.
    case dock
    case otherDesktop

    var words: String {
        switch self {
        case .hidden: "Hidden"
        case .dock: "In the Dock"
        case .otherDesktop: "On another desktop"
        }
    }
}

/// One window as the window server lists it.
struct ListedWindow: Equatable {
    let number: Int
    let pid: Int32
    let layer: Int
    /// Global display coordinates with the origin at the top left, as the window server gives them.
    let bounds: CGRect
    let alpha: Double

    /// Whether this window, lying over another, hides what is under it. Only ordinary windows count.
    /// Apps put clear windows the size of a whole display at the floating level and above (an
    /// assistant's overlay, the menu bar, the Dock), and the window server cannot say which pixels
    /// of a window are clear; counting those would call every window behind them covered.
    var hides: Bool {
        layer == 0 && alpha > 0.05 && bounds.width > 1 && bounds.height > 1
    }
}
