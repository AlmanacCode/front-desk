// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit

// The app and the cursor renderer use the same images. Rasterize at 64 pixels for a small tag
// on either Retina or standard displays. An opaque paper tile gives every mark steady contrast.
let source = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let side = 64
let bounds = CGRect(x: 0, y: 0, width: side, height: side)

func draw(file: String?, inset: CGFloat) throws -> Data {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let context = NSGraphicsContext(bitmapImageRep: bitmap)
    else { throw CocoaError(.fileWriteUnknown) }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    NSColor.white.setFill()
    NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14).fill()
    let inner = bounds.insetBy(dx: inset, dy: inset)
    if let file {
        guard let glyph = NSImage(contentsOf: source.appending(path: file)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        glyph.draw(in: inner, from: .zero, operation: .sourceOver, fraction: 1)
    } else {
        NSColor(white: 0.24, alpha: 1).setStroke()
        let ring = NSBezierPath(ovalIn: inner)
        ring.lineWidth = 6
        ring.stroke()
    }
    guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    return png
}

try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for (names, file, inset): ([String], String?, CGFloat) in [
    (["Codex"], "openai-blossom.svg", 2),
    (["Claude"], "claude.svg", 15),
    (["Gemini", "Antigravity"], "googlegemini.svg", 15),
    (["Unknown"], nil, 21),
] {
    let png = try draw(file: file, inset: inset)
    for name in names {
        try png.write(to: output.appending(path: "\(name).png"))
    }
}
