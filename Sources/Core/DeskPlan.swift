// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// Where the agent desk's displays go. A desk display stands to the right of the person's displays,
/// above the top of the rightmost one, so it meets theirs at one corner at most: the person's
/// pointer can't slide onto it along an edge, and none of their displays moves to make room.
public enum DeskPlan {
    /// The identity every desk display wears: macOS keeps a colour profile and a stored arrangement
    /// per vendor, product and serial number, so the desk reuses one set instead of making new ones.
    /// The serial is the slot plus one. The host also tells desk displays from the person's by it.
    public static let vendor: UInt32 = 0x1A2B
    public static let product: UInt32 = 0x0F0D

    /// At most this many desk displays at once: each one makes macOS reconfigure every display and
    /// reread every colour profile it knows, which a Mac with many feels as stutter.
    public static let maximumDisplays = 3

    /// Each desk display's size in points. It runs at twice the pixels where macOS allows.
    public static let width = 1_440.0
    public static let height = 900.0

    /// The name System Settings shows for desk `slot`.
    public static func name(slot: Int) -> String { slot == 0 ? "Agent Desk" : "Agent Desk \(slot + 1)" }

    /// How a desk display meets the person's displays, the closest contact of any of them.
    public enum Contact: Comparable, Sendable {
        case apart
        case corner
        case edge
        case overlap
    }

    /// The top-left corner for desk number `slot` (0 first), every desk `width` × `height` points.
    /// Desk 0 meets the rightmost person display at that display's top-right corner; each later
    /// desk stands right of the one before it, touching only desks. Nil without a person display.
    public static func origin(slot: Int, width: Double, height: Double, person: [Rect]) -> (x: Double, y: Double)? {
        guard slot >= 0, width > 0, height > 0 else { return nil }
        // Rightmost; of two with the same right edge, the higher, so the desk sits above both.
        guard let rightmost = person.max(by: { ($0.x + $0.width, -$0.y) < ($1.x + $1.width, -$1.y) }) else {
            return nil
        }
        return (rightmost.x + rightmost.width + Double(slot) * width, rightmost.y - height)
    }

    /// The closest contact between `desk` and any of the person's displays.
    public static func contact(_ desk: Rect, person: [Rect]) -> Contact {
        person.map { contact(desk, $0) }.max() ?? .apart
    }

    private static func contact(_ a: Rect, _ b: Rect) -> Contact {
        let across = min(a.x + a.width, b.x + b.width) - max(a.x, b.x)
        let down = min(a.y + a.height, b.y + b.height) - max(a.y, b.y)
        if across < 0 || down < 0 { return .apart }
        if across > 0 && down > 0 { return .overlap }
        if across > 0 || down > 0 { return .edge }
        return .corner
    }
}
