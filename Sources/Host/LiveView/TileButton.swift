// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import SwiftUI

/// A small ink capsule with one word on a tile ("Stop", "Hide"). It takes the first click, since the
/// live view never becomes the active app, and works on release inside it, as a button does.
@MainActor
final class TileButton: NSView {
    private let title: String
    private let action: () -> Void
    private let text = CATextLayer()
    private var pressed = false

    private static let font = NSFont.systemFont(ofSize: 11, weight: .semibold)

    init(title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(hex: 0x1C1C1C).withAlphaComponent(0.86).cgColor
        layer?.cornerRadius = 10
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        text.string = title
        text.font = Self.font
        text.fontSize = 11
        text.alignmentMode = .center
        text.foregroundColor = NSColor(Ink.tagPaper).cgColor
        layer?.addSublayer(text)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var fittingSize: NSSize {
        let width = (title as NSString).size(withAttributes: [.font: Self.font]).width.rounded(.up)
        return NSSize(width: width + 18, height: 20)
    }

    override func layout() {
        super.layout()
        text.frame = CGRect(x: 0, y: 3, width: bounds.width, height: 14)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        text.contentsScale = window?.backingScaleFactor ?? 2
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func accessibilityPerformPress() -> Bool {
        action()
        return true
    }

    override func mouseDown(with event: NSEvent) {
        pressed = true
        layer?.opacity = 0.7
    }

    override func mouseUp(with event: NSEvent) {
        layer?.opacity = 1
        guard pressed else { return }
        pressed = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
    }
}
