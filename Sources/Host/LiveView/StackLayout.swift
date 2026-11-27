// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import CoreGraphics

/// Where the live view's tiles sit: a stack in one corner of a display, the front tile in the
/// corner itself and each tile behind it stepped toward the middle of the screen. AppKit screen
/// coordinates (origin at the bottom left).
enum StackLayout {
    /// Points between the front tile and the edges of the display's usable area (above the Dock,
    /// below the menu bar).
    static let inset: CGFloat = 16

    /// Each tile behind the front one moves this far across and this far in, so a corner of every
    /// tile shows without the stack covering much more of the screen than one tile does.
    static let step = CGSize(width: 28, height: 22)

    /// At most this many tiles show; a fourth agent's window waits for a place. Three stacked tiles
    /// stay readable; more would cover what the user is doing.
    static let visibleTiles = 3

    /// How far ahead a released throw is carried when choosing its corner. A flick toward a corner
    /// reaches it; a slow drop lands where it was let go.
    static let throwAhead = 0.25

    /// The frame of tile `index` (0 is the front) of `size`, stacked in `corner` of `area`.
    static func frame(index: Int, size: CGSize, corner: Corner, in area: CGRect) -> CGRect {
        let across = CGFloat(index) * step.width
        let inward = CGFloat(index) * step.height
        let x = corner.isRight ? area.maxX - inset - size.width - across : area.minX + inset + across
        let y = corner.isTop ? area.maxY - inset - size.height - inward : area.minY + inset + inward
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    /// The corner, and the area it belongs to, that a stack let go at `center` with `velocity`
    /// (points per second) settles in: the corner nearest where the throw would carry it.
    static func corner(releasedAt center: CGPoint, velocity: CGVector, areas: [CGRect]) -> (Corner, CGRect)? {
        let carried = CGPoint(x: center.x + velocity.dx * throwAhead, y: center.y + velocity.dy * throwAhead)
        var best: (corner: Corner, area: CGRect, distance: CGFloat)?
        for area in areas {
            for corner in Corner.allCases {
                let point = corner.point(of: area)
                let distance = hypot(point.x - carried.x, point.y - carried.y)
                if distance < best?.distance ?? .infinity { best = (corner, area, distance) }
            }
        }
        return best.map { ($0.corner, $0.area) }
    }
}

/// A corner of a display, where the stack rests.
enum Corner: String, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight

    var isRight: Bool { self == .topRight || self == .bottomRight }
    var isTop: Bool { self == .topLeft || self == .topRight }

    /// The corner's point in `area`.
    func point(of area: CGRect) -> CGPoint {
        CGPoint(x: isRight ? area.maxX : area.minX, y: isTop ? area.maxY : area.minY)
    }
}
