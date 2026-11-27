// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import CoreGraphics
import ScreenCaptureKit

/// macOS 15 and later can ask for separate consent on capture. Try only a pixel of
/// the setup window, discard it, and only run after the person clicks Try Screen Access.
enum ScreenAccessCheck {
    static var needsConsent: Bool {
        if #available(macOS 15, *) { return true }
        return false
    }

    static func tryWindow(_ number: Int) async -> Bool {
        await withCheckedContinuation { result in
            SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: true) { content, _ in
                guard let window = content?.windows.first(where: { Int($0.windowID) == number }) else {
                    result.resume(returning: false)
                    return
                }
                let configuration = SCStreamConfiguration()
                configuration.width = 2
                configuration.height = 2
                let filter = SCContentFilter(desktopIndependentWindow: window)
                SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) { image, _ in
                    result.resume(returning: image != nil)
                }
            }
        }
    }
}
