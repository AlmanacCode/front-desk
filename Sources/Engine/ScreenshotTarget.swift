// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import CoreGraphics
import Foundation

/// Pixel input uses the delivered image's resize ratio and the live window's backing scale.
/// After a display mode change or a move between displays, those can refer to different scales.
struct ScreenshotTarget: Sendable {
    let window: Window
    let geometry: Frame?

    func matches(_ current: Frame?) -> Bool {
        geometry != nil && geometry == current
    }

    struct Frame: Sendable, Equatable {
        let size: CGSize
        let displays: [Display]
        let intersections: [CGDirectDisplayID]
        let spanningOrigin: CGPoint?

        init(frame: CGRect, displays: [Display]) {
            size = frame.size
            self.displays = displays
            intersections = displays.filter { $0.bounds.intersects(frame) }.map(\.id)
            spanningOrigin = intersections.count > 1 ? frame.origin : nil
        }

        static func current(_ window: Window) -> Frame? {
            guard let number = CGWindowID(exactly: window.number),
                let rows = CGWindowListCopyWindowInfo([.optionIncludingWindow], number) as? [NSDictionary],
                let row = rows.first(where: { $0[kCGWindowNumber] as? CGWindowID == number }),
                row[kCGWindowOwnerPID] as? Int32 == window.pid,
                let bounds = row[kCGWindowBounds] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: bounds),
                let displays = Display.current()
            else { return nil }
            return Frame(frame: frame, displays: displays)
        }
    }

    struct Display: Sendable, Equatable {
        let id: CGDirectDisplayID
        let bounds: CGRect
        let pixelWidth: Int
        let pixelHeight: Int
        let mode: Int32

        static func current() -> [Display]? {
            var count: UInt32 = 0
            guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
            var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
            guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return nil }
            let displays = ids.prefix(Int(count)).sorted().compactMap { id -> Display? in
                guard let mode = CGDisplayCopyDisplayMode(id) else { return nil }
                return Display(
                    id: id, bounds: CGDisplayBounds(id), pixelWidth: mode.pixelWidth, pixelHeight: mode.pixelHeight,
                    mode: mode.ioDisplayModeID)
            }
            return displays.count == count ? displays : nil
        }
    }
}
