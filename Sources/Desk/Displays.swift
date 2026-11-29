// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import CoreGraphics

/// One display as the arrangement check compares it.
struct DisplayState: Equatable {
    let id: CGDirectDisplayID
    let frame: Rect
    /// The display it mirrors; 0 when it mirrors none.
    let mirrors: CGDirectDisplayID
    let isMain: Bool
}

enum Displays {
    /// Every active display, the desk's own included.
    static func active() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    /// Whether the display wears the desk's identity.
    static func isDesk(_ id: CGDirectDisplayID) -> Bool {
        CGDisplayVendorNumber(id) == DeskPlan.vendor && CGDisplayModelNumber(id) == DeskPlan.product
    }

    /// The person's displays: every active one that is not a desk display.
    static func person() -> [DisplayState] {
        active().filter { !isDesk($0) }.map(state).sorted { $0.id < $1.id }
    }

    static func state(_ id: CGDirectDisplayID) -> DisplayState {
        DisplayState(id: id, frame: frame(id), mirrors: CGDisplayMirrorsDisplay(id), isMain: CGDisplayIsMain(id) != 0)
    }

    static func frame(_ id: CGDirectDisplayID) -> Rect {
        let bounds = CGDisplayBounds(id)
        return Rect(x: bounds.origin.x, y: bounds.origin.y, width: bounds.width, height: bounds.height)
    }

    /// Pixels per point of the display's current mode.
    static func scale(_ id: CGDirectDisplayID) -> Double {
        guard let mode = CGDisplayCopyDisplayMode(id), mode.width > 0 else { return 1 }
        return Double(mode.pixelWidth) / Double(mode.width)
    }
}
