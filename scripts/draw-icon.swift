// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors
//
// Draws the app icon: a paper name tag clipped to a lanyard, with an ink cursor printed where the
// name goes, on a wine tile. Writes a macOS .iconset folder for iconutil.
//
//   swift scripts/draw-icon.swift <out.iconset> [--dev]
//
// The design is drawn on Apple's 1024 px icon grid (an 824 px tile, inset 100 px) and rendered at
// each size from the same paths, so every size is sharp rather than scaled down.

import AppKit

let arguments = CommandLine.arguments.dropFirst()
guard let output = arguments.first else {
    FileHandle.standardError.write(Data("usage: draw-icon.swift <out.iconset> [--dev]\n".utf8))
    exit(64)
}
let development = arguments.contains("--dev")

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// A rounded rectangle with continuous (squircle-like) corners, close to Apple's tile shape.
func continuousRect(_ rect: CGRect, radius: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let r = min(radius, min(rect.width, rect.height) / 2)
    // 1.18 extends each corner's curve along the edge, which is what makes the corner continuous.
    let k: CGFloat = 1.18
    let e = r * k
    let (minX, minY, maxX, maxY) = (rect.minX, rect.minY, rect.maxX, rect.maxY)
    path.move(to: CGPoint(x: minX + e, y: minY))
    path.addLine(to: CGPoint(x: maxX - e, y: minY))
    path.addCurve(
        to: CGPoint(x: maxX, y: minY + e), control1: CGPoint(x: maxX - e * 0.32, y: minY),
        control2: CGPoint(x: maxX, y: minY + e * 0.32))
    path.addLine(to: CGPoint(x: maxX, y: maxY - e))
    path.addCurve(
        to: CGPoint(x: maxX - e, y: maxY), control1: CGPoint(x: maxX, y: maxY - e * 0.32),
        control2: CGPoint(x: maxX - e * 0.32, y: maxY))
    path.addLine(to: CGPoint(x: minX + e, y: maxY))
    path.addCurve(
        to: CGPoint(x: minX, y: maxY - e), control1: CGPoint(x: minX + e * 0.32, y: maxY),
        control2: CGPoint(x: minX, y: maxY - e * 0.32))
    path.addLine(to: CGPoint(x: minX, y: minY + e))
    path.addCurve(
        to: CGPoint(x: minX + e, y: minY), control1: CGPoint(x: minX, y: minY + e * 0.32),
        control2: CGPoint(x: minX + e * 0.32, y: minY))
    path.closeSubpath()
    return path
}

/// The macOS arrow pointer, tip at the origin, pointing up-left, 1 unit = 1 pt of a 22 pt cursor.
func arrow(tip: CGPoint, scale: CGFloat) -> CGPath {
    let points: [CGPoint] = [
        CGPoint(x: 0, y: 0), CGPoint(x: 0, y: -16.2), CGPoint(x: 3.9, y: -12.6), CGPoint(x: 6.6, y: -18.9),
        CGPoint(x: 9.3, y: -17.8), CGPoint(x: 6.7, y: -11.6), CGPoint(x: 11.8, y: -11.6),
    ]
    let path = CGMutablePath()
    path.addLines(between: points.map { CGPoint(x: tip.x + $0.x * scale, y: tip.y + $0.y * scale) })
    path.closeSubpath()
    return path
}

func draw(in context: CGContext, pixels: CGFloat) {
    let unit = pixels / 1024
    context.scaleBy(x: unit, y: unit)
    // Small sizes get slightly heavier details, so the tag still reads at 16 and 32 px.
    let small = pixels <= 64

    // The tile and its shadow.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = continuousRect(tile, radius: 185)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: color(0x000000, 0.32))
    context.addPath(tilePath)
    context.setFillColor(color(0x7A1E42))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(tilePath)
    context.clip()
    let wine = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [color(0xA8395F), color(0x8C264C), color(0x5E1431)] as CFArray, locations: [0, 0.45, 1])
    if let wine {
        context.drawLinearGradient(
            wine, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    }
    // A soft light from the top left, so the tile has depth without a gloss.
    let glow = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [color(0xFFFFFF, 0.16), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])
    if let glow {
        context.drawRadialGradient(
            glow, startCenter: CGPoint(x: 330, y: 860), startRadius: 0, endCenter: CGPoint(x: 330, y: 860),
            endRadius: 620, options: [])
    }

    // The lanyard: a woven ink strap from the top edge down to the clip.
    let strapWidth: CGFloat = small ? 132 : 118
    let strap = CGRect(x: 512 - strapWidth / 2, y: 640, width: strapWidth, height: 300)
    context.setFillColor(color(0x1E1A1C))
    context.fill(strap)
    if !small {
        // Stitching down both sides of the strap.
        context.setStrokeColor(color(0xFFFFFF, 0.22))
        context.setLineWidth(4)
        context.setLineDash(phase: 0, lengths: [16, 12])
        for x in [strap.minX + 16, strap.maxX - 16] {
            context.move(to: CGPoint(x: x, y: strap.minY + 70))
            context.addLine(to: CGPoint(x: x, y: strap.maxY))
        }
        context.strokePath()
        context.setLineDash(phase: 0, lengths: [])
    }
    context.restoreGState()

    // The tag, turned a few degrees as if it hangs a little off true.
    context.saveGState()
    context.translateBy(x: 512, y: 452)
    context.rotate(by: -4.5 * .pi / 180)
    let tag = CGRect(x: -304, y: -226, width: 608, height: 452)
    let tagPath = continuousRect(tag, radius: 46)
    let slot = CGRect(x: -86, y: tag.maxY - 92, width: 172, height: 38)
    let slotPath = CGPath(roundedRect: slot, cornerWidth: 19, cornerHeight: 19, transform: nil)
    let card = CGMutablePath()
    card.addPath(tagPath)
    card.addPath(slotPath)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: color(0x2A0614, 0.55))
    context.addPath(card)
    context.setFillColor(color(0xFBFAF7))
    context.fillPath(using: .evenOdd)
    context.restoreGState()

    // Paper: a faint warm falloff toward the bottom edge.
    context.saveGState()
    context.addPath(card)
    context.clip(using: .evenOdd)
    let paper = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [color(0xFFFFFF), color(0xF6F3EC), color(0xECE7DC)] as CFArray, locations: [0, 0.6, 1])
    if let paper {
        context.drawLinearGradient(
            paper, start: CGPoint(x: 0, y: tag.maxY), end: CGPoint(x: 0, y: tag.minY), options: [])
    }
    // The printed band across the top of the tag, under the slot: where "hello" would be.
    context.setFillColor(color(0x8C264C))
    context.fill(CGRect(x: tag.minX, y: tag.maxY - 146, width: tag.width, height: small ? 34 : 26))
    context.restoreGState()

    // The clip: a metal jaw through the slot, and the ring that holds the strap.
    let jaw = CGRect(x: -64, y: slot.minY - 6, width: 128, height: 98)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -6), blur: 10, color: color(0x000000, 0.35))
    let jawPath = CGPath(roundedRect: jaw, cornerWidth: 18, cornerHeight: 18, transform: nil)
    context.addPath(jawPath)
    let steel = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [color(0xF2F0EC), color(0xB9B4AC), color(0x8E8981)] as CFArray, locations: [0, 0.55, 1])
    context.clip()
    if let steel {
        context.drawLinearGradient(
            steel, start: CGPoint(x: jaw.minX, y: 0), end: CGPoint(x: jaw.maxX, y: 0), options: [])
    }
    context.restoreGState()
    context.setStrokeColor(color(0x5E5953, 0.6))
    context.setLineWidth(3)
    context.addPath(jawPath)
    context.strokePath()
    // The ring at the top of the jaw, where the strap loops through.
    context.setStrokeColor(color(0xD8D4CD))
    context.setLineWidth(small ? 22 : 16)
    context.addPath(
        CGPath(
            roundedRect: CGRect(x: -44, y: jaw.maxY - 8, width: 88, height: 70), cornerWidth: 30, cornerHeight: 30,
            transform: nil))
    context.strokePath()

    // Where the name goes: an ink cursor, and the line it would be written on.
    let baseline = tag.minY + 104
    context.setStrokeColor(color(0x1C1C1C, 0.22))
    context.setLineWidth(small ? 12 : 6)
    context.move(to: CGPoint(x: tag.minX + 92, y: baseline))
    context.addLine(to: CGPoint(x: tag.maxX - 92, y: baseline))
    context.strokePath()

    let cursor = arrow(tip: CGPoint(x: -176, y: baseline + 196), scale: small ? 10.5 : 9.2)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -5), blur: 8, color: color(0x000000, 0.25))
    context.addPath(cursor)
    context.setFillColor(color(0x1C1C1C))
    context.fillPath()
    context.restoreGState()
    context.addPath(cursor)
    context.setStrokeColor(color(0xFFFFFF))
    context.setLineWidth(small ? 0 : 9)
    context.setLineJoin(.round)
    if !small { context.strokePath() }
    context.addPath(cursor)
    context.setFillColor(color(0x1C1C1C))
    context.fillPath()

    // A written name in ink: three soft strokes, short of the edge, like a signature.
    if !small {
        context.setStrokeColor(color(0x1C1C1C, 0.85))
        context.setLineWidth(15)
        context.setLineCap(.round)
        let y = baseline + 52
        context.move(to: CGPoint(x: -40, y: y))
        context.addCurve(
            to: CGPoint(x: 62, y: y + 6), control1: CGPoint(x: -10, y: y + 52), control2: CGPoint(x: 30, y: y - 40))
        context.addCurve(
            to: CGPoint(x: 160, y: y + 14), control1: CGPoint(x: 92, y: y + 50), control2: CGPoint(x: 126, y: y - 26))
        context.addCurve(
            to: CGPoint(x: 206, y: y + 30), control1: CGPoint(x: 180, y: y + 40), control2: CGPoint(x: 196, y: y + 20))
        context.strokePath()
    }
    context.restoreGState()

    if development {
        // A small ochre "DEV" plate on the corner, so the development build is never mistaken.
        let plate = CGRect(x: 664, y: 132, width: 236, height: 100)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -6), blur: 12, color: color(0x000000, 0.35))
        context.addPath(CGPath(roundedRect: plate, cornerWidth: 50, cornerHeight: 50, transform: nil))
        context.setFillColor(color(0xD39A2C))
        context.fillPath()
        context.restoreGState()
        if !small {
            let text = NSAttributedString(
                string: "DEV",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 62, weight: .heavy),
                    .foregroundColor: NSColor(cgColor: color(0x2A1A05)) ?? .black,
                    .kern: 4,
                ])
            let line = CTLineCreateWithAttributedString(text)
            let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
            context.textPosition = CGPoint(
                x: plate.midX - bounds.width / 2 - bounds.minX, y: plate.midY - bounds.height / 2 - bounds.minY)
            CTLineDraw(line, context)
        }
    }
}

func render(pixels: Int) -> Data? {
    guard
        let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.interpolationQuality = .high
    context.setShouldAntialias(true)
    draw(in: context, pixels: CGFloat(pixels))
    guard let image = context.makeImage() else { return nil }
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
}

let folder = URL(filePath: output, directoryHint: .isDirectory)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        guard let data = render(pixels: points * scale) else {
            FileHandle.standardError.write(Data("draw-icon: could not render \(name)\n".utf8))
            exit(70)
        }
        try data.write(to: folder.appending(path: name))
    }
}
