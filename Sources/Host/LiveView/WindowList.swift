// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import CoreGraphics
import Darwin
import Foundation

/// What the window server says about windows, for the live view. Every read is a call to the
/// window server only, never to an app, so a hung app cannot slow the live view down.
enum WindowList {
    /// Every window on screen, front to back.
    static func onScreen() -> [ListedWindow] {
        listed(CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID))
    }

    /// Include panels at other levels. A new panel can be the result of a background action.
    static func onScreenNumbers(of pid: Int32) -> Set<Int> {
        guard
            let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [NSDictionary]
        else { return [] }
        var numbers = Set<Int>()
        for row in rows where row[kCGWindowOwnerPID] as? Int32 == pid {
            guard let number = row[kCGWindowNumber] as? Int else { return [] }
            numbers.insert(number)
        }
        return numbers
    }

    /// The receiving window's process, without scanning other windows.
    static func owner(of number: CGWindowID) -> Int32? {
        let rows = CGWindowListCopyWindowInfo([.optionIncludingWindow], number) as? [NSDictionary]
        return rows?.first?[kCGWindowOwnerPID] as? Int32
    }

    /// The current presentation of one exact receiver. A window number can be reused by another process.
    static func frame(of target: Window) -> Rect? {
        let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(target.number))
        guard let window = listed(info).first, window.number == target.number, window.pid == target.pid else {
            return nil
        }
        let frame = window.bounds
        return Rect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height)
    }

    /// Whether the window exists, on screen or not.
    static func exists(_ number: Int) -> Bool {
        exists(number, ownedBy: nil) == true
    }

    static func exists(_ number: Int, ownedBy pid: Int32?) -> Bool? {
        let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number)) as? [NSDictionary]
        return exists(number, ownedBy: pid, in: rows)
    }

    static func exists(_ number: Int, ownedBy pid: Int32?, in rows: [NSDictionary]?) -> Bool? {
        guard let rows else { return nil }
        guard !rows.isEmpty else { return false }
        // This query requests only the exact window. Inconsistent or missing identity data
        // cannot establish closure. Its frame and title are irrelevant to ownership.
        guard rows.count == 1, let row = rows.first, row[kCGWindowNumber] as? Int == number else { return nil }
        guard let pid else { return true }
        return (row[kCGWindowOwnerPID] as? Int32).map { $0 == pid }
    }

    /// Every display's bounds, in the window list's coordinates.
    static func displays() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map(CGDisplayBounds)
    }

    /// A pixel route needs a current, unscaled WindowServer presentation on an active display.
    static func pointsMiss(_ target: Window) -> PointsMiss? {
        guard
            let info =
                (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(target.number))
                as? [NSDictionary])?.first,
            let listed = listed([info] as CFArray).first, listed.number == target.number,
            listed.pid == target.pid
        else { return .unresolved }
        guard (info[kCGWindowIsOnscreen] as? Bool) == true,
            displays().contains(where: { $0.intersects(listed.bounds) })
        else { return .notOnScreen }
        guard let own = ownSize(target.number) else { return .unresolved }
        let thumbnail =
            listed.bounds.width < own.width * WindowSight.stripScale
            && listed.bounds.height < own.height * WindowSight.stripScale
        guard thumbnail else { return nil }
        return UserDefaults(suiteName: "com.apple.WindowManager")?.bool(forKey: "GloballyEnabled") == true
            ? .stageStrip : .unresolved
    }

    /// The window's own size. With Stage Manager on, the window list gives the size of the small
    /// picture at the side of the screen instead; the window server's private
    /// `SLSGetWindowBounds` keeps the window's own. Nil when macOS no longer has it.
    static func ownSize(_ number: Int) -> CGSize? {
        guard let bounds = windowBounds else { return nil }
        var rect = CGRect.zero
        guard bounds.call(bounds.connection, UInt32(number), &rect) == 0, rect.width > 0 else { return nil }
        return rect.size
    }

    private typealias MainConnection = @convention(c) () -> Int32
    private typealias Bounds = @convention(c) (Int32, UInt32, UnsafeMutablePointer<CGRect>) -> Int32

    private struct WindowBounds {
        let connection: Int32
        let call: Bounds
    }

    private static let windowBounds: WindowBounds? = {
        guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
            let main = dlsym(skyLight, "SLSMainConnectionID"), let bounds = dlsym(skyLight, "SLSGetWindowBounds")
        else { return nil }
        return WindowBounds(
            connection: unsafeBitCast(main, to: MainConnection.self)(), call: unsafeBitCast(bounds, to: Bounds.self))
    }()

    private static func listed(_ info: CFArray?) -> [ListedWindow] {
        guard let rows = info as? [NSDictionary] else { return [] }
        return rows.compactMap { row in
            guard let number = row[kCGWindowNumber] as? Int, let pid = row[kCGWindowOwnerPID] as? Int32,
                let layer = row[kCGWindowLayer] as? Int, let bounds = row[kCGWindowBounds] as? NSDictionary,
                let rect = CGRect(dictionaryRepresentation: bounds)
            else { return nil }
            return ListedWindow(
                number: number, pid: pid, layer: layer, bounds: rect,
                alpha: row[kCGWindowAlpha] as? Double ?? 1)
        }
    }
}
