// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import Wire

/// Floating live preview cards for background browser tabs, reusing Front Desk's `TilePanel` and
/// `TileView` so Chrome tabs driven via `Page.startScreencast` look and behave identically to
/// native macOS window tiles — with zero macOS Screen Recording indicator.
@MainActor
final class BrowserLiveDeck {
    @MainActor
    struct Press {
        private var start: CGPoint?

        mutating func down(_ point: CGPoint) { start = point }

        mutating func dragged(_ point: CGPoint) {
            if let start, hypot(point.x - start.x, point.y - start.y) >= LiveView.dragDistance {
                self.start = nil
            }
        }

        mutating func clicked(at point: CGPoint) -> Bool {
            dragged(point)
            defer { start = nil }
            return start != nil
        }
    }

    private struct Card {
        let panel: TilePanel
        let view: TileView
        var profileID: String
        var tabID: Int
        var press = Press()
    }

    private let stop: (SessionKey) -> Void
    private let focus: (String, Int) -> Void
    private var cards: [SessionKey: Card] = [:]
    private var hidden: Set<SessionKey> = []

    init(stop: @escaping (SessionKey) -> Void, focus: @escaping (String, Int) -> Void) {
        self.stop = stop
        self.focus = focus
    }

    func show(_ frame: BrowserLiveFrame) {
        guard !hidden.contains(frame.session) else { return }
        if var existing = cards[frame.session] {
            // The same panel can start showing a different tab mid-gesture.
            if existing.profileID != frame.profileID || existing.tabID != frame.tabID {
                existing.press = Press()
            }
            existing.profileID = frame.profileID
            existing.tabID = frame.tabID
            cards[frame.session] = existing
            existing.view.show(frame.image)
            return
        }
        let size = LiveTile.cardSize(for: CGSize(width: frame.image.width, height: frame.image.height))
        let origin = cornerOrigin(for: size, index: cards.count)
        let session = frame.session
        let pointer = TileView.Pointer(
            down: { [weak self] point in self?.cards[session]?.press.down(point) },
            dragged: { [weak self] point in self?.cards[session]?.press.dragged(point) },
            up: { [weak self] point in
                guard let self, self.cards[session]?.press.clicked(at: point) == true,
                    let card = self.cards[session]
                else { return }
                self.focus(card.profileID, card.tabID)
            })
        let view = TileView(
            nameTag: frame.nameTag,
            mark: AgentIcons.presenceMark(for: frame.nameTag),
            hue: NSColor(Ink.accent),
            icon: nil,
            pointer: pointer,
            stop: { [weak self] in self?.stop(session) },
            hide: { [weak self] in self?.hide(session) })
        let panelFrame = CGRect(origin: origin, size: size).insetBy(dx: -TileView.margin, dy: -TileView.margin)
        let panel = TilePanel(frame: panelFrame)
        panel.contentView = view
        view.show(frame.image)
        panel.orderFrontRegardless()
        view.animateIn(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        cards[session] = Card(panel: panel, view: view, profileID: frame.profileID, tabID: frame.tabID)
    }

    func dismiss(_ session: SessionKey) {
        hidden.remove(session)
        guard let card = cards.removeValue(forKey: session) else { return }
        card.view.animateOut(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
            card.panel.orderOut(nil)
        }
    }

    private func hide(_ session: SessionKey) {
        hidden.insert(session)
        guard let card = cards.removeValue(forKey: session) else { return }
        card.panel.orderOut(nil)
    }

    private func cornerOrigin(for size: CGSize, index: Int) -> CGPoint {
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let inset: CGFloat = 18
        let offset = CGFloat(index) * (size.height + 12)
        return CGPoint(x: screen.minX + inset, y: screen.minY + inset + offset)
    }
}
