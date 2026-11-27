// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import CoreGraphics
import Darwin
import Dispatch

/// Reads a window's backing store without opening a ScreenCaptureKit stream or activating its
/// app. The preview and the screenshot child otherwise compete for the same capture service.
@MainActor
final class WindowStream {
    private let number: Int
    private let show: (CGImage) -> Void
    private var capture: Task<Void, Never>?
    private var interval: Duration?
    private(set) var lastPicture: ContinuousClock.Instant?

    private static let queue = DispatchQueue(label: "live view capture", qos: .utility)

    init(window number: Int, show: @escaping (CGImage) -> Void) {
        self.number = number
        self.show = show
    }

    deinit { capture?.cancel() }

    /// One frame in flight per tile. Cancellation discards a frame that returns after its tile
    /// stopped showing, even if another capture for this window has already started.
    func want(_ interval: Duration?) {
        guard interval != self.interval else { return }
        self.interval = interval
        capture?.cancel()
        capture = nil
        guard let interval, Self.capturer != nil else { return }
        capture = Task { [weak self, number] in
            while !Task.isCancelled {
                let next = ContinuousClock.now + interval
                let picture = await withCheckedContinuation { continuation in
                    Self.queue.async { continuation.resume(returning: Self.picture(of: number)) }
                }
                guard let self, !Task.isCancelled else { return }
                if let picture {
                    self.lastPicture = .now
                    self.show(picture)
                }
                do {
                    try await ContinuousClock().sleep(until: next, tolerance: interval / 10)
                } catch {
                    return
                }
            }
        }
    }

    private typealias MainConnection = @convention(c) () -> Int32
    private typealias Capture =
        @convention(c) (Int32, UnsafeMutablePointer<UInt32>, Int32, UInt32) -> Unmanaged<CFArray>?

    private struct Capturer: Sendable {
        let connection: MainConnection
        let capture: Capture
    }

    // The upstream screenshot adapter uses the same SPI for windows on another Space. If macOS
    // drops it, leave the tile on its placeholder. Keep the library loaded for the function pointers.
    private nonisolated static let capturer: Capturer? = {
        guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        else { return nil }
        guard let main = dlsym(skyLight, "SLSMainConnectionID"), let capture = dlsym(skyLight, "SLSHWCaptureWindowList")
        else {
            dlclose(skyLight)
            return nil
        }
        return Capturer(
            connection: unsafeBitCast(main, to: MainConnection.self),
            capture: unsafeBitCast(capture, to: Capture.self))
    }()

    private nonisolated static func picture(of number: Int) -> CGImage? {
        guard Permissions.live(.screenRecording), let capturer, var window = UInt32(exactly: number),
            let size = WindowList.ownSize(number)
        else { return nil }
        // Use the backing-store pixels, without Space clipping or Stage Manager's transform.
        // These are the same options as the window screenshot path.
        let ignoreGlobalClip: UInt32 = 1 << 11
        let backingResolution: UInt32 = 1 << 8
        let fullWindow: UInt32 = 1 << 19
        let options = ignoreGlobalClip | backingResolution | fullWindow
        guard let images = capturer.capture(capturer.connection(), &window, 1, options)?.takeRetainedValue(),
            CFArrayGetCount(images) > 0,
            let first = CFArrayGetValueAtIndex(images, 0)
        else { return nil }
        let image = Unmanaged<CGImage>.fromOpaque(first).takeUnretainedValue()
        guard CFGetTypeID(image) == CGImage.typeID,
            isFullWindow(width: image.width, height: image.height, ownSize: size)
        else { return nil }
        return image
    }

    /// Backing pixels may be 1× or 2×, but the frame must cover the window at its own aspect.
    /// Allow pixel rounding, including when the window's geometry has fractional points.
    nonisolated static func isFullWindow(width: Int, height: Int, ownSize: CGSize) -> Bool {
        guard ownSize.width.isFinite, ownSize.height.isFinite, ownSize.width > 0, ownSize.height > 0,
            CGFloat(width) + 1 >= ownSize.width, CGFloat(height) + 1 >= ownSize.height
        else { return false }
        let scale = min(CGFloat(width) / ownSize.width, CGFloat(height) / ownSize.height)
        return CGFloat(width) - ownSize.width * scale <= 2 && CGFloat(height) - ownSize.height * scale <= 2
    }
}
