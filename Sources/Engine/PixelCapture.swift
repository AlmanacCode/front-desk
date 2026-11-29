// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Wire

/// Picture coordinates use the actual exported image dimensions, including when it was scaled.
struct PixelCapture {
    let window: Window
    let width: Int
    let height: Int
    let capturedFrame: Rect?

    /// Moving the window preserves picture coordinates. Resizing it can put another control there.
    func stillFits(_ frame: Rect?) -> Bool {
        guard let capturedFrame, let frame, capturedFrame.width > 0, capturedFrame.height > 0 else { return false }
        return capturedFrame.width == frame.width && capturedFrame.height == frame.height
    }

    func contains(_ input: EngineInput) -> Bool {
        switch input {
        case .clickPoint(let point, _), .scroll(.point(let point), _, _): contains(point)
        case .drag(let start, let end): contains(start) && contains(end)
        default: true
        }
    }

    private func contains(_ point: ScreenshotPoint) -> Bool {
        point.x >= 0 && point.x < Double(width) && point.y >= 0 && point.y < Double(height)
    }
}
