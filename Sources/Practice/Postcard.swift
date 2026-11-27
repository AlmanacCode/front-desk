// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit

/// The postcard the practice agent writes: paper, a stamp, a line down the middle, the message on
/// the left and the address on the right. The message is an ordinary text view, so the agent
/// reaches it the way it reaches any app.
@MainActor
final class Postcard {
    let window: NSWindow
    private let message: NSTextView
    private let card: PostcardView

    init(frame: NSRect, recipient: String) {
        window = NSWindow(
            contentRect: frame, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered,
            defer: false)
        window.title = "Postcard"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = Paper.color
        card = PostcardView(frame: NSRect(origin: .zero, size: frame.size), recipient: recipient)
        window.contentView = card

        let scroll = NSScrollView(frame: NSRect(x: 26, y: 26, width: frame.width / 2 - 38, height: frame.height - 74))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        message = NSTextView(frame: scroll.bounds)
        message.drawsBackground = false
        message.isRichText = false
        message.font = NSFont(
            descriptor: NSFont.systemFont(ofSize: 15).fontDescriptor.withDesign(.serif)
                ?? NSFont.systemFont(ofSize: 15).fontDescriptor, size: 15)
        message.textColor = Paper.ink
        message.insertionPointColor = Paper.ink
        message.textContainerInset = .zero
        message.textContainer?.lineFragmentPadding = 0
        message.setAccessibilityLabel("Message")
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        message.defaultParagraphStyle = paragraph
        message.typingAttributes[.paragraphStyle] = paragraph
        scroll.documentView = message
        card.addSubview(scroll)
    }

    /// Shows the postcard without taking the keyboard from setup, with the message ready to type in.
    func show() {
        window.orderFrontRegardless()
        window.makeFirstResponder(message)
    }

    /// The postmark that lands once the user stops the agent.
    func postmark(_ text: String) {
        card.postmark(text)
    }
}

enum Paper {
    static let color = NSColor(srgbRed: 0.984, green: 0.980, blue: 0.969, alpha: 1)
    static let ink = NSColor(srgbRed: 0.110, green: 0.110, blue: 0.110, alpha: 1)
    static let muted = NSColor(srgbRed: 0.431, green: 0.416, blue: 0.388, alpha: 1)
    static let line = NSColor(srgbRed: 0.851, green: 0.827, blue: 0.780, alpha: 1)
    static let wine = NSColor(srgbRed: 0.549, green: 0.149, blue: 0.298, alpha: 1)
}

/// Draws the postcard's paper, stamp, divider and address lines.
private final class PostcardView: NSView {
    private let recipient: String
    private var mark: String?

    init(frame: NSRect, recipient: String) {
        self.recipient = recipient
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override var isFlipped: Bool { true }

    func postmark(_ text: String) {
        mark = text
        needsDisplay = true
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard !reduceMotion, let layer else { return }
        let pop = CAKeyframeAnimation(keyPath: "transform.scale")
        pop.values = [1.0, 1.012, 1.0]
        pop.duration = 0.3
        layer.add(pop, forKey: "postmark")
    }

    override func draw(_ dirtyRect: NSRect) {
        Paper.color.setFill()
        bounds.fill()
        let middle = bounds.width / 2
        Paper.line.setStroke()
        let divider = NSBezierPath()
        divider.move(to: NSPoint(x: middle, y: 52))
        divider.line(to: NSPoint(x: middle, y: bounds.height - 26))
        divider.lineWidth = 1
        divider.stroke()

        drawStamp(in: NSRect(x: bounds.width - 26 - 62, y: 34, width: 62, height: 74))
        for (index, y) in [150.0, 186.0, 222.0].enumerated() {
            Paper.line.setStroke()
            let rule = NSBezierPath()
            rule.move(to: NSPoint(x: middle + 22, y: y))
            rule.line(to: NSPoint(x: bounds.width - 26, y: y))
            rule.lineWidth = 1
            rule.stroke()
            let words = [recipient, "Your Mac", ""][index]
            words.draw(
                at: NSPoint(x: middle + 24, y: y - 22),
                withAttributes: [.font: NSFont.systemFont(ofSize: 14, weight: .regular), .foregroundColor: Paper.muted])
        }
        if let mark { drawPostmark(mark, at: NSPoint(x: middle - 6, y: bounds.height - 88)) }
    }

    /// A perforated stamp with the name tag on it.
    private func drawStamp(in rect: NSRect) {
        let edge = NSBezierPath(rect: rect)
        NSColor.white.setFill()
        edge.fill()
        let perforation: CGFloat = 4
        Paper.color.setFill()
        var x = rect.minX
        while x <= rect.maxX {
            NSBezierPath(
                ovalIn: NSRect(
                    x: x - perforation / 2, y: rect.minY - perforation / 2, width: perforation, height: perforation)
            ).fill()
            NSBezierPath(
                ovalIn: NSRect(
                    x: x - perforation / 2, y: rect.maxY - perforation / 2, width: perforation, height: perforation)
            ).fill()
            x += perforation * 1.8
        }
        var y = rect.minY
        while y <= rect.maxY {
            NSBezierPath(
                ovalIn: NSRect(
                    x: rect.minX - perforation / 2, y: y - perforation / 2, width: perforation, height: perforation)
            ).fill()
            NSBezierPath(
                ovalIn: NSRect(
                    x: rect.maxX - perforation / 2, y: y - perforation / 2, width: perforation, height: perforation)
            ).fill()
            y += perforation * 1.8
        }
        let inner = rect.insetBy(dx: 6, dy: 6)
        Paper.wine.setFill()
        inner.fill()
        // The tag on the stamp: a paper card with its clip.
        let tag = NSRect(x: inner.midX - 16, y: inner.midY - 8, width: 32, height: 22)
        Paper.color.setFill()
        NSBezierPath(roundedRect: tag, xRadius: 3, yRadius: 3).fill()
        Paper.ink.setFill()
        NSBezierPath(rect: NSRect(x: inner.midX - 2, y: inner.minY, width: 4, height: tag.minY - inner.minY + 3)).fill()
        Paper.wine.setFill()
        NSBezierPath(rect: NSRect(x: tag.minX, y: tag.minY + 6, width: tag.width, height: 2)).fill()
    }

    /// A round wine postmark with the given word, pressed across the message's corner.
    private func drawPostmark(_ text: String, at center: NSPoint) {
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: center.x, yBy: center.y)
        transform.rotate(byDegrees: -12)
        transform.concat()
        Paper.wine.withAlphaComponent(0.85).setStroke()
        let outer = NSBezierPath(ovalIn: NSRect(x: -46, y: -46, width: 92, height: 92))
        outer.lineWidth = 2.5
        outer.stroke()
        let inner = NSBezierPath(ovalIn: NSRect(x: -38, y: -38, width: 76, height: 76))
        inner.lineWidth = 1
        inner.stroke()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .heavy), .foregroundColor: Paper.wine.withAlphaComponent(0.85),
            .kern: 1.6,
        ]
        let word = text.uppercased() as NSString
        let size = word.size(withAttributes: attributes)
        word.draw(at: NSPoint(x: -size.width / 2, y: -size.height / 2), withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
    }
}
