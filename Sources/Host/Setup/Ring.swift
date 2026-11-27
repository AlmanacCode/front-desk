// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import QuartzCore

/// A ring of round dots around one thing on screen: a capsule, perfectly even, with as many dots
/// as fit at about 9 pt apart, so the gap where the loop closes matches every other gap.
struct DottedRing {
    let path: CGPath
    /// The distance between dots that divides the loop evenly.
    let spacing: CGFloat

    /// 3.4 pt dots: light enough to read as a mark, not a frame.
    static let dot: CGFloat = 3.4

    init(around rect: CGRect) {
        let radius = rect.height / 2
        path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let length = 2 * (rect.width - 2 * radius) + 2 * .pi * radius
        spacing = length / max((length / 9).rounded(), 8)
    }
}

/// The ring on screen: a click-through window over the thing it rings, on every Space.
@MainActor
final class RingOverlay {
    /// Room around the ringed frame for the ring's spring and the window's edge.
    private static let margin: CGFloat = 16
    private var window: NSWindow?
    private var drawn: CGRect?
    /// Above System Settings for its rows; above the menu bar for the menu bar item.
    private let level: NSWindow.Level

    init(level: NSWindow.Level = .floating) {
        self.level = level
    }

    /// Rings `frame` (AppKit screen coordinates), drawing it once and then following it.
    func show(around frame: NSRect) {
        let ring = frame.insetBy(dx: -8, dy: -7)
        let windowFrame = ring.insetBy(dx: -Self.margin, dy: -Self.margin)
        let window = self.window ?? Self.makeWindow(level: level)
        self.window = window
        if let drawn, abs(drawn.width - ring.width) < 2, abs(drawn.height - ring.height) < 2 {
            // The list scrolled or the window moved: the same ring follows without redrawing.
            if window.frame.origin != windowFrame.origin { window.setFrameOrigin(windowFrame.origin) }
            return
        }
        let animate = drawn == nil
        drawn = ring
        window.setFrame(windowFrame, display: false)
        let local = CGRect(x: Self.margin, y: Self.margin, width: ring.width, height: ring.height)
        draw(DottedRing(around: local), in: window, animate: animate)
        window.orderFrontRegardless()
    }

    /// The switch is on: the ring fades away before the stamp lands.
    func hide() {
        guard let window, drawn != nil else { return }
        drawn = nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            window.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                window.orderOut(nil)
                window.alphaValue = 1
            }
        }
    }

    private func draw(_ ring: DottedRing, in window: NSWindow, animate: Bool) {
        guard let root = window.contentView?.layer else { return }
        root.sublayers?.forEach { $0.removeFromSuperlayer() }
        let dots = CAShapeLayer()
        dots.frame = root.bounds
        dots.path = ring.path
        dots.fillColor = nil
        let dark = window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        dots.strokeColor = NSColor(hex: dark ? 0xEC7398 : 0xA8305C).cgColor
        // Zero-length dashes with round caps are round dots.
        dots.lineWidth = DottedRing.dot
        dots.lineCap = .round
        dots.lineDashPattern = [0, NSNumber(value: Double(ring.spacing))]
        dots.shadowColor = NSColor.black.cgColor
        dots.shadowOpacity = 0.15
        dots.shadowRadius = 1.5
        dots.shadowOffset = CGSize(width: 0, height: -1)
        root.addSublayer(dots)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        // While it waits, the dots drift along the loop, one dot every 2.4 s: alive, never busy.
        let drift = CABasicAnimation(keyPath: "lineDashPhase")
        drift.fromValue = 0
        drift.toValue = -ring.spacing
        drift.duration = 2.4
        drift.repeatCount = .infinity
        dots.add(drift, forKey: "drift")
        guard animate else { return }
        // It opens from a small ring on the row's centre to full size, overshooting a touch.
        let grow = CASpringAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.3
        grow.toValue = 1
        grow.stiffness = 260
        grow.damping = 20
        grow.duration = grow.settlingDuration
        dots.add(grow, forKey: "grow")
        let appear = CABasicAnimation(keyPath: "opacity")
        appear.fromValue = 0
        appear.toValue = 1
        appear.duration = 0.18
        dots.add(appear, forKey: "appear")
    }

    private static func makeWindow(level: NSWindow.Level) -> NSWindow {
        let window = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = level
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let view = NSView()
        view.wantsLayer = true
        window.contentView = view
        return window
    }
}

/// A rounded rectangle walked clockwise from the left end of its top side: where a point at a
/// given distance is, which way is out, and how far along its straight side it lies.
