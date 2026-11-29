// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import SwiftUI
import Wire

/// One agent's tile: its panel and view, the capture of the window it works in, and where the
/// tile is on its way to. The live view decides what it shows and where it goes.
@MainActor
final class LiveTile {
    let session: SessionKey
    private(set) var working: WorkingWindow
    let panel: TilePanel
    let view: TileView
    /// Where the card's bottom-left corner is, on its way to its place in the stack.
    var spring: TileSpring
    private(set) var cardSize: CGSize
    /// The ask face it shows, while its agent needs the person.
    private(set) var asking: AskFace?
    private var ownSize: CGSize?
    private var stream: WindowStream?
    /// When the window went off screen; a picture after this shows it after all.
    private var awaySince: ContinuousClock.Instant?

    /// The card is this wide; its height follows the window's shape within the limits below.
    static let width: CGFloat = 220
    static let heights: ClosedRange<CGFloat> = 100...320

    init(
        _ working: WorkingWindow, ownSize: CGSize?, at origin: CGPoint, pointer: TileView.Pointer,
        stop: @escaping () -> Void, hide: @escaping () -> Void
    ) {
        session = working.session
        self.working = working
        cardSize = Self.cardSize(for: ownSize)
        self.ownSize = ownSize
        spring = TileSpring(position: origin)
        let icon = NSRunningApplication(processIdentifier: working.app.pid)?.icon
        view = TileView(
            nameTag: working.nameTag, mark: AgentIcons.presenceMark(for: working.nameTag),
            hue: NSColor(AgentHue.of(working.agent)), icon: icon, pointer: pointer,
            stop: stop,
            hide: hide)
        panel = TilePanel(frame: Self.panelFrame(origin: origin, size: cardSize))
        panel.contentView = view
        view.showPlaceholder(nil)
        startStream()
    }

    static func cardSize(for ownSize: CGSize?) -> CGSize {
        guard let ownSize, ownSize.width > 0, ownSize.height > 0 else { return CGSize(width: width, height: 150) }
        let height = (width * ownSize.height / ownSize.width).rounded()
        return CGSize(width: width, height: min(max(height, heights.lowerBound), heights.upperBound))
    }

    private static func panelFrame(origin: CGPoint, size: CGSize) -> CGRect {
        CGRect(origin: origin, size: size).insetBy(dx: -TileView.margin, dy: -TileView.margin)
    }

    /// The agent moved on to another window, or the window changed shape.
    func update(_ working: WorkingWindow, ownSize: CGSize?) {
        self.ownSize = ownSize
        let moved = working.window != self.working.window
        self.working = working
        resize()
        if moved {
            stream?.want(nil)
            stream = nil
            awaySince = nil
            view.showPlaceholder(nil)
            startStream()
        }
    }

    /// The card's size: the window's shape, or the ask face's while it asks.
    private func resize() {
        let size = asking == nil ? Self.cardSize(for: ownSize) : CGSize(width: Self.width, height: AskFace.height)
        guard size != cardSize else { return }
        cardSize = size
        panel.setFrame(Self.panelFrame(origin: spring.position, size: size), display: true)
    }

    /// Shows the ask face, or the picture again with nil. No picture is taken while it asks: the
    /// face covers it, and the person may be typing a password in that window.
    func ask(_ face: AskFace?, actions: AskFace.Actions) {
        guard face != asking else { return }
        asking = face
        if let face {
            capture(front: nil)
            view.showAsk(face, actions: actions)
        } else {
            view.hideAsk()
        }
        resize()
    }

    private func startStream() {
        let view = view
        stream = WindowStream(window: working.window.number) { picture in view.show(picture) }
    }

    /// How often the tile's picture changes: the front tile often, the others now and then, and
    /// none at all (nil) when the tile is not showing or the agent is done.
    func capture(front: Bool?) {
        let front = asking == nil ? front : nil
        stream?.want(front.map { $0 ? Timing.liveViewFrontFrame : Timing.liveViewBackFrame })
    }

    /// The window is hidden, in the Dock or on another desktop: its icon and where it is, unless a
    /// picture came after it went (some windows keep drawing off screen).
    func away(_ sight: WindowSight, place: AwayPlace) {
        if sight == .away {
            let since = awaySince ?? .now
            awaySince = since
            if let last = stream?.lastPicture, last > since { return }
            view.showPlaceholder(place.words)
        } else if awaySince != nil {
            awaySince = nil
            view.hidePlaceholder()
        }
    }

    /// Puts the card's corner at `origin`.
    func place(_ origin: CGPoint) {
        panel.setFrameOrigin(CGPoint(x: origin.x - TileView.margin, y: origin.y - TileView.margin))
    }

    func arrive(reduceMotion: Bool) {
        place(spring.position)
        panel.orderFrontRegardless()
        view.animateIn(reduceMotion: reduceMotion)
    }

    func leave(reduceMotion: Bool) {
        capture(front: nil)
        view.animateOut(reduceMotion: reduceMotion) { [panel] in panel.orderOut(nil) }
    }

    /// Whether the screen point is on the card.
    func contains(_ point: CGPoint) -> Bool {
        CGRect(origin: spring.position, size: cardSize).contains(point)
    }
}
