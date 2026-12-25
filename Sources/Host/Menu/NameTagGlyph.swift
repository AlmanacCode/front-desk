// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Wire

/// The menu bar glyph: the app icon's name tag, drawn as a template image so it takes the menu
/// bar's colour. Outline when idle, filled while an agent works, and an outline with a dot when
/// something needs the user. Drawn from paths, so it is sharp at every scale.
enum NameTagGlyph {
    enum State {
        case idle
        case working
        case needsYou
    }

    /// 19 × 16 pt: the height of the menu bar's own symbols, a little wider for the dot.
    static let size = NSSize(width: 19, height: 16)

    static func image(_ state: State) -> NSImage {
        let image = NSImage(size: size, flipped: false) { _ in
            draw(state)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription =
            switch state {
            case .idle: Product.name
            case .working: "\(Product.name): an agent is working"
            case .needsYou: "\(Product.name): needs you"
            }
        return image
    }

    private static func draw(_ state: State) {
        NSColor.black.set()
        // The tag, a landscape card a few points under the clip.
        let card = NSRect(x: 1.5, y: 1.25, width: 14, height: 10.5)
        let body = NSBezierPath(roundedRect: card, xRadius: 2.4, yRadius: 2.4)
        // The lanyard strap from the top edge, and the clip's jaw biting the card's top edge.
        let strap = NSBezierPath(rect: NSRect(x: 7.4, y: 12.4, width: 2.2, height: 3.6))
        let jaw = NSBezierPath(roundedRect: NSRect(x: 6.5, y: 9.9, width: 4, height: 3.1), xRadius: 0.8, yRadius: 0.8)
        // Where the name goes: a small cursor and the line it would be written on.
        let cursor = arrow(tip: NSPoint(x: 4.6, y: 9.1), scale: 0.36)
        let name = NSBezierPath(
            roundedRect: NSRect(x: 9.2, y: 4.4, width: 4.4, height: 1.3), xRadius: 0.65, yRadius: 0.65)

        switch state {
        case .idle, .needsYou:
            body.lineWidth = 1.3
            if state == .needsYou {
                // The dot sits on the card's top-right corner; the card's outline stops short of it.
                NSGraphicsContext.saveGraphicsState()
                let gap = NSBezierPath(rect: NSRect(origin: .zero, size: size))
                gap.append(NSBezierPath(ovalIn: NSRect(x: 11.6, y: 7.6, width: 7.4, height: 7.4)))
                gap.windingRule = .evenOdd
                gap.addClip()
                body.stroke()
                cursor.fill()
                name.fill()
                NSGraphicsContext.restoreGraphicsState()
                NSBezierPath(ovalIn: NSRect(x: 12.8, y: 8.8, width: 5, height: 5)).fill()
            } else {
                body.stroke()
                cursor.fill()
                name.fill()
            }
            strap.fill()
            jaw.fill()
        case .working:
            let filled = NSBezierPath()
            filled.append(body)
            filled.append(cursor)
            filled.append(name)
            filled.windingRule = .evenOdd
            filled.fill()
            strap.fill()
            jaw.fill()
        }
    }

    /// The arrow pointer, tip at `tip`, pointing up and to the left.
    static func arrow(tip: NSPoint, scale: CGFloat) -> NSBezierPath {
        let points: [NSPoint] = [
            NSPoint(x: 0, y: 0), NSPoint(x: 0, y: -16.2), NSPoint(x: 3.9, y: -12.6), NSPoint(x: 6.6, y: -18.9),
            NSPoint(x: 9.3, y: -17.8), NSPoint(x: 6.7, y: -11.6), NSPoint(x: 11.8, y: -11.6),
        ]
        let path = NSBezierPath()
        for (index, point) in points.enumerated() {
            let placed = NSPoint(x: tip.x + point.x * scale, y: tip.y + point.y * scale)
            if index == 0 { path.move(to: placed) } else { path.line(to: placed) }
        }
        path.close()
        return path
    }
}
