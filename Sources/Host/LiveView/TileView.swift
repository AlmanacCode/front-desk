// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import QuartzCore
import SwiftUI

/// One tile of the live view: the window's live picture on a card, the agent's name tag in the
/// top left, Stop in the top right (Hide beside it while the pointer is over the tile), and the
/// finished and stopped looks. Draws only; the tile's owner decides what it shows.
@MainActor
final class TileView: NSView {
    /// What the pointer did on the tile, outside its buttons, in screen points.
    struct Pointer {
        let down: (NSPoint) -> Void
        let dragged: (NSPoint) -> Void
        let up: (NSPoint) -> Void
    }

    /// Room around the card for its shadow.
    static let margin: CGFloat = 18
    static let cornerRadius: CGFloat = 8

    private let body = CALayer()
    private let card = CALayer()
    private let picture = CALayer()
    private let placeholder = CALayer()
    private let placeholderIcon = CALayer()
    private let placeholderText = CATextLayer()
    private let scrim = CALayer()
    private let doneIcon = CALayer()
    private let check = CAShapeLayer()
    private let checkMark = CAShapeLayer()
    private let note = CATextLayer()
    private let tagPill = CALayer()
    private let tagDot = CALayer()
    private let tagText = CATextLayer()
    private let stopButton: TileButton
    private let hideButton: TileButton
    private let pointer: Pointer
    /// The question, over the card, while the agent needs the person.
    private var askView: FirstMouseHostingView<AskFaceView>?
    private let nameTagText: String
    /// The agent's app icon on its name tag, as setup shows it; without one, its hue dot.
    private let hasMark: Bool

    init(
        nameTag: String, mark: NSImage?, hue: NSColor, icon: NSImage?, pointer: Pointer,
        stop: @escaping () -> Void, hide: @escaping () -> Void
    ) {
        self.pointer = pointer
        nameTagText = nameTag
        hasMark = mark != nil
        stopButton = TileButton(title: "Stop", action: stop)
        hideButton = TileButton(title: "Hide", action: hide)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        build(nameTag: nameTag, mark: mark, hue: hue, icon: icon)
        addSubview(stopButton)
        addSubview(hideButton)
        hideButton.alphaValue = 0
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The card's frame in this view.
    var cardFrame: CGRect { bounds.insetBy(dx: Self.margin, dy: Self.margin) }

    private func build(nameTag: String, mark: NSImage?, hue: NSColor, icon: NSImage?) {
        guard let root = layer else { return }
        body.shadowColor = NSColor.black.cgColor
        body.shadowOpacity = 0.16
        body.shadowRadius = 10
        body.shadowOffset = CGSize(width: 0, height: -6)
        root.addSublayer(body)

        card.cornerRadius = Self.cornerRadius
        card.cornerCurve = .continuous
        card.masksToBounds = true
        card.borderWidth = 1
        body.addSublayer(card)

        picture.contentsGravity = .resizeAspect
        card.addSublayer(picture)

        placeholderIcon.contents = icon
        placeholderIcon.contentsGravity = .resizeAspect
        placeholder.addSublayer(placeholderIcon)
        placeholderText.alignmentMode = .center
        placeholderText.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        placeholderText.fontSize = 12
        placeholder.addSublayer(placeholderText)
        card.addSublayer(placeholder)

        scrim.backgroundColor = NSColor.black.withAlphaComponent(0.35).cgColor
        scrim.opacity = 0
        card.addSublayer(scrim)
        doneIcon.contents = icon
        doneIcon.contentsGravity = .resizeAspect
        doneIcon.opacity = 0
        card.addSublayer(doneIcon)
        check.opacity = 0
        checkMark.strokeColor = NSColor(Ink.tagPaper).cgColor
        checkMark.fillColor = nil
        checkMark.lineWidth = 1.8
        checkMark.lineCap = .round
        checkMark.lineJoin = .round
        check.addSublayer(checkMark)
        card.addSublayer(check)
        note.alignmentMode = .center
        note.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        note.fontSize = 13
        note.foregroundColor = NSColor(Ink.tagPaper).cgColor
        note.opacity = 0
        card.addSublayer(note)

        tagPill.backgroundColor = NSColor(Ink.tagPaper).cgColor
        tagPill.borderColor = NSColor.black.withAlphaComponent(0.12).cgColor
        tagPill.borderWidth = 0.5
        tagPill.cornerRadius = 4
        if let mark {
            tagDot.contents = mark
            tagDot.contentsGravity = .resizeAspect
        } else {
            tagDot.backgroundColor = hue.cgColor
            tagDot.cornerRadius = 3
        }
        tagPill.addSublayer(tagDot)
        tagText.string = nameTag
        tagText.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        tagText.fontSize = 11
        tagText.foregroundColor = NSColor(Ink.tagText).cgColor
        tagText.truncationMode = .end
        tagPill.addSublayer(tagText)
        card.addSublayer(tagPill)
        setAccessibilityLabel("Live view: \(nameTag)")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let frame = cardFrame
        // Grows and shrinks from its own centre; the tile's corner stays where the stack put it.
        body.bounds = CGRect(origin: .zero, size: frame.size)
        body.position = CGPoint(x: frame.midX, y: frame.midY)
        body.shadowPath = CGPath(
            roundedRect: body.bounds, cornerWidth: Self.cornerRadius, cornerHeight: Self.cornerRadius, transform: nil)
        card.frame = body.bounds
        picture.frame = card.bounds
        placeholder.frame = card.bounds
        scrim.frame = card.bounds
        let iconSide = min(44, card.bounds.height * 0.4)
        placeholderIcon.frame = CGRect(
            x: card.bounds.midX - iconSide / 2, y: card.bounds.midY - iconSide / 2 + 8, width: iconSide,
            height: iconSide)
        placeholderText.frame = CGRect(
            x: 8, y: placeholderIcon.frame.minY - 24, width: card.bounds.width - 16, height: 16)
        doneIcon.frame = placeholderIcon.frame.offsetBy(dx: 0, dy: -8)
        let checkSide: CGFloat = 18
        check.frame = CGRect(
            x: doneIcon.frame.maxX - checkSide * 0.6, y: doneIcon.frame.minY - checkSide * 0.4, width: checkSide,
            height: checkSide)
        check.path = CGPath(ellipseIn: check.bounds, transform: nil)
        let mark = CGMutablePath()
        mark.move(to: CGPoint(x: checkSide * 0.28, y: checkSide * 0.52))
        mark.addLine(to: CGPoint(x: checkSide * 0.44, y: checkSide * 0.34))
        mark.addLine(to: CGPoint(x: checkSide * 0.73, y: checkSide * 0.68))
        checkMark.path = mark
        note.frame = CGRect(x: 8, y: card.bounds.midY - 9, width: card.bounds.width - 16, height: 18)
        layoutTag()
        askView?.frame = frame
        let stop = stopButton.fittingSize
        stopButton.frame = CGRect(
            x: frame.maxX - 6 - stop.width, y: frame.maxY - 6 - stop.height, width: stop.width, height: stop.height)
        let hide = hideButton.fittingSize
        hideButton.frame = CGRect(
            x: stopButton.frame.minX - 4 - hide.width, y: stopButton.frame.minY, width: hide.width, height: hide.height)
        CATransaction.commit()
    }

    private func layoutTag() {
        let width = (nameTagText as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold)
        ])
        .width.rounded(.up)
        // Leaves room for Stop and Hide on a narrow tile.
        let textWidth = min(width, card.bounds.width - 110)
        let lead: CGFloat = hasMark ? 22 : 17
        tagPill.frame = CGRect(x: 6, y: card.bounds.height - 6 - 20, width: textWidth + lead + 7, height: 20)
        tagDot.frame = hasMark ? CGRect(x: 4, y: 3, width: 14, height: 14) : CGRect(x: 7, y: 7, width: 6, height: 6)
        tagText.frame = CGRect(x: lead, y: 3, width: textWidth, height: 14)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for text in [placeholderText, tagText, note] { text.contentsScale = scale }
        for layer in [picture, placeholderIcon, doneIcon, check, checkMark, tagDot] { layer.contentsScale = scale }
        card.borderWidth = 1 / scale
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        colorsForAppearance()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        colorsForAppearance()
        viewDidChangeBackingProperties()
    }

    private func colorsForAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            card.backgroundColor = NSColor(Ink.paper).cgColor
            card.borderColor = NSColor(Ink.line).cgColor
            placeholderText.foregroundColor = NSColor(Ink.muted).cgColor
            check.fillColor = NSColor(Ink.accent).cgColor
        }
    }

    // Looks.

    /// A new picture of the window.
    func show(_ image: CGImage) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.contents = image
        placeholder.opacity = 0
        CATransaction.commit()
    }

    /// The app's icon on the card, with a line beneath it, while there is no picture to show.
    func showPlaceholder(_ text: String?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeholderText.string = text
        placeholder.opacity = 1
        CATransaction.commit()
    }

    /// Back to the latest picture, after a placeholder.
    func hidePlaceholder() {
        guard hasPicture else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeholder.opacity = 0
        CATransaction.commit()
    }

    var hasPicture: Bool { picture.contents != nil }

    /// The agent needs the person: the card turns to its ask face. Stop and Hide make way; the
    /// menu keeps Stop.
    func showAsk(_ face: AskFace, actions: AskFace.Actions) {
        let root = AskFaceView(face: face, actions: actions)
        if let askView {
            askView.rootView = root
        } else {
            let view = FirstMouseHostingView(rootView: root)
            view.sizingOptions = []
            view.wantsLayer = true
            view.layer?.cornerRadius = Self.cornerRadius
            view.layer?.cornerCurve = .continuous
            view.layer?.masksToBounds = true
            addSubview(view, positioned: .above, relativeTo: nil)
            askView = view
            needsLayout = true
        }
        controls(visible: false)
    }

    /// Back to the picture.
    func hideAsk() {
        guard let askView else { return }
        askView.removeFromSuperview()
        self.askView = nil
        controls(visible: true)
    }

    var isAsking: Bool { askView != nil }

    /// The agent finished: the picture dims, the app's icon comes in and a check springs onto it.
    func showDone(reduceMotion: Bool) {
        controls(visible: false)
        fade(scrim, to: 1)
        fade(doneIcon, to: 1)
        let delay = Timing.liveViewCheck.timeInterval
        let appear = CABasicAnimation(keyPath: "opacity")
        appear.fromValue = 0
        appear.toValue = 1
        appear.beginTime = CACurrentMediaTime() + delay
        appear.duration = Timing.liveViewFade.timeInterval
        appear.fillMode = .backwards
        check.opacity = 1
        check.add(appear, forKey: "appear")
        guard !reduceMotion else { return }
        let pop = CASpringAnimation(perceptualDuration: Timing.liveViewAppear.timeInterval, bounce: 0.2)
        pop.keyPath = "transform.scale"
        pop.fromValue = 0.3
        pop.toValue = 1
        pop.beginTime = appear.beginTime
        pop.fillMode = .backwards
        check.add(pop, forKey: "pop")
    }

    /// The user stopped the agent: the picture dims under one word.
    func showStopped() {
        controls(visible: false)
        note.string = "Stopped"
        fade(scrim, to: 1)
        fade(note, to: 1)
        fade(check, to: 0)
        fade(doneIcon, to: 0)
    }

    private func controls(visible: Bool) {
        stopButton.isHidden = !visible
        hideButton.isHidden = !visible
    }

    private func fade(_ layer: CALayer, to opacity: Float) {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = layer.presentation()?.opacity ?? layer.opacity
        animation.toValue = opacity
        animation.duration = Timing.liveViewFade.timeInterval
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.opacity = opacity
        layer.add(animation, forKey: "fade")
    }

    /// The tile comes in from its corner: a quick spring up from 0.72 of its size while it fades
    /// in. With Reduce Motion, only the fade.
    func animateIn(reduceMotion: Bool) {
        let fadeIn = CABasicAnimation(keyPath: "opacity")
        fadeIn.fromValue = 0
        fadeIn.toValue = 1
        fadeIn.duration = Timing.liveViewFade.timeInterval
        fadeIn.timingFunction = CAMediaTimingFunction(name: .easeOut)
        body.add(fadeIn, forKey: "fade")
        guard !reduceMotion else { return }
        let grow = CASpringAnimation(perceptualDuration: Timing.liveViewAppear.timeInterval, bounce: 0.12)
        grow.keyPath = "transform.scale"
        grow.fromValue = 0.72
        grow.toValue = 1
        body.add(grow, forKey: "grow")
    }

    /// The tile goes: it shrinks a little and fades. `done` runs once it has gone.
    func animateOut(reduceMotion: Bool, done: @escaping @MainActor () -> Void) {
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { done() } }
        let fadeOut = CABasicAnimation(keyPath: "opacity")
        fadeOut.fromValue = 1
        fadeOut.toValue = 0
        fadeOut.duration = Timing.liveViewFade.timeInterval
        fadeOut.timingFunction = CAMediaTimingFunction(name: .easeIn)
        body.opacity = 0
        body.add(fadeOut, forKey: "fade")
        if !reduceMotion {
            let shrink = CABasicAnimation(keyPath: "transform.scale")
            shrink.fromValue = 1
            shrink.toValue = 0.86
            shrink.duration = Timing.liveViewFade.timeInterval
            shrink.timingFunction = CAMediaTimingFunction(name: .easeIn)
            body.transform = CATransform3DMakeScale(0.86, 0.86, 1)
            body.add(shrink, forKey: "shrink")
        }
        CATransaction.commit()
    }

    // The pointer.

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hover(true) }
    override func mouseExited(with event: NSEvent) { hover(false) }

    private func hover(_ on: Bool) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Timing.liveViewFade.timeInterval
            hideButton.animator().alphaValue = on ? 1 : 0
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // The shadow's margin lets clicks through to whatever is beneath.
        let local = convert(point, from: superview)
        guard cardFrame.contains(local) else { return nil }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) { pointer.down(NSEvent.mouseLocation) }
    override func mouseDragged(with event: NSEvent) { pointer.dragged(NSEvent.mouseLocation) }
    override func mouseUp(with event: NSEvent) { pointer.up(NSEvent.mouseLocation) }

}

/// A hosting view whose buttons work on the first click: the tile's panel never becomes key, so
/// no click is spent making it so.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
