// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import CoreGraphics
import Testing

@testable import Host

@Suite("ScreenOCR")
struct ScreenOCRTests {
    @Test("recognizes rendered canvas button labels and finds coordinates")
    func recognizesRenderedLabels() throws {
        let width = 640
        let height = 240
        let rep = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: width,
                pixelsHigh: height,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0))

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 34, weight: .bold),
            .foregroundColor: NSColor.black,
        ]
        NSAttributedString(string: "Upload Report", attributes: attrs).draw(at: NSPoint(x: 40, y: 150))
        NSAttributedString(string: "Cancel", attributes: attrs).draw(at: NSPoint(x: 420, y: 40))
        NSGraphicsContext.restoreGraphicsState()

        let cgImage = try #require(rep.cgImage)
        let blocks = try ScreenOCR.recognize(
            image: cgImage, viewportWidth: Double(width), viewportHeight: Double(height)
        ).get()

        #expect(!blocks.isEmpty)
        let upload = try #require(ScreenOCR.findMatch("upload", in: blocks))
        #expect(upload.text.lowercased().contains("upload"))
        #expect(upload.x > 20 && upload.x < 350)
        #expect(upload.y > 10 && upload.y < 140)

        let cancel = try #require(ScreenOCR.findMatch("cancel", in: blocks))
        #expect(cancel.x > 380 && cancel.x < 600)
        #expect(cancel.y > 120 && cancel.y < 230)
    }
}
