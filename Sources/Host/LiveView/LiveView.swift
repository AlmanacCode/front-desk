// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import Darwin
import Wire

/// The live view: a small floating tile for each agent working in a window the user can't see
/// (covered, in Stage Manager's strip, minimised, hidden or on another desktop), showing that window
/// live. A hidden app's window shows its last picture, or the word Hidden.
/// At most three stack in a corner of the display in use, the agent that acted last in front.
/// Each has Stop; a click brings its window in front. Once shown, the tile stays until release
/// and shows a short check when its agent finishes. Needs Screen Recording; without it
/// there is no live view, and `computer doctor` says so.
///
/// Fed only by `Sessions`' events; it never asks an app anything except, on the user's click, to
/// put a window in front.
@MainActor
final class LiveView: NSObject {
    private let stop: (SessionKey) -> Void
    /// The buttons of an ask face; the asks themselves come from `AskDesk`.
    var askActions = AskFace.Actions(primary: { _ in }, notNow: { _ in }, done: { _ in }, stay: { _ in })
    /// The faces of agents that need the person, by session. Their tiles show whatever the window's
    /// sight and the screen access, in front of the others: an ask needs no picture.
    private var asking: [SessionKey: AskFace] = [:]
    private var agents: [SessionKey: Followed] = [:]
    /// The agents in the order they last acted, the latest first.
    private var recency: [SessionKey] = []
    private var tiles: [SessionKey: LiveTile] = [:]
    /// The order the tiles stand in, front first. Follows `recency`, except while the user drags.
    private var stack: [SessionKey] = []
    private var corner: Corner
    /// The usable area of the display the stack is on.
    private var area: CGRect?
    private var placedByUser = false
    private var drag: Drag?
    private var timer: Timer?
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval?
    private var canSee = true

    private struct Followed {
        var working: WorkingWindow
        var phase: Phase = .working
        var hiddenByUser = false
        var sight = WindowSight.inSight
        var sightSince: ContinuousClock.Instant
        /// Once the window has been out of sight long enough, keep its tile for the app hold.
        var previewStarted = false
        /// Where the window is while it is away, once its app has said.
        var place = AwayPlace.otherDesktop
    }

    private enum Phase: Equatable {
        case working
        case done(since: ContinuousClock.Instant)
        case stopped(since: ContinuousClock.Instant)
    }

    private struct Drag {
        let session: SessionKey
        /// From the card's corner to the pointer.
        let grab: CGVector
        let start: CGPoint
        var pointer: CGPoint
        var time: CFTimeInterval
        var velocity = CGVector.zero
        var moved = false
    }

    /// Points the pointer must move before a press on a tile is a drag rather than a click.
    private static let dragDistance: CGFloat = 4
    private static let cornerKey = "LiveViewCorner"

    init(stop: @escaping (SessionKey) -> Void) {
        self.stop = stop
        corner = UserDefaults.standard.string(forKey: Self.cornerKey).flatMap(Corner.init) ?? .bottomRight
    }

    // What the sessions say.

    func apply(_ event: SessionEvent) {
        let now = ContinuousClock.now
        switch event {
        case .workingIn(let working):
            if var followed = agents[working.session] {
                if followed.phase != .working { retireTile(working.session) }
                if followed.working.window != working.window {
                    followed.sight = .inSight
                    followed.sightSince = now
                    followed.place = .otherDesktop
                }
                followed.working = working
                followed.phase = .working
                agents[working.session] = followed
                tiles[working.session]?.update(working, ownSize: WindowList.ownSize(working.window.number))
            } else {
                agents[working.session] = Followed(working: working, sightSince: now)
            }
            recency.removeAll { $0 == working.session }
            recency.insert(working.session, at: 0)
            if timer == nil {
                startLooking()
                look()
            }
        case .working(let sessions):
            let holding = Set(sessions.map(\.session))
            for (key, followed) in agents where !holding.contains(key) {
                switch followed.phase {
                case .working: finish(key, at: now)
                case .done, .stopped: break
                }
            }
        case .happened(let entry) where entry.step == .stoppedByUser:
            stopped(entry.session, at: now)
        case .happened, .released, .asks, .yieldedToPerson:
            return
        }
    }

    /// The agents that need the person now, each with the window its ask is about, oldest first.
    func show(asks: [(face: AskFace, working: WorkingWindow)]) {
        let now = ContinuousClock.now
        let before = Set(asking.keys)
        asking = [:]
        for (face, working) in asks {
            asking[working.session] = face
            // An agent that asked before it acted has no tile to put the face on yet.
            if agents[working.session] == nil {
                agents[working.session] = Followed(working: working, sightSince: now)
            }
        }
        // Asking tiles stand in front, the oldest ask first.
        for (_, working) in asks.reversed() where !before.contains(working.session) {
            recency.removeAll { $0 == working.session }
            recency.insert(working.session, at: 0)
        }
        if timer == nil, !asking.isEmpty { startLooking() }
        reconcile()
    }

    /// The agent let go of its apps: a tile on screen shows its check for a moment, then goes.
    private func finish(_ key: SessionKey, at now: ContinuousClock.Instant) {
        guard let tile = tiles[key] else {
            forget(key)
            return
        }
        agents[key]?.phase = .done(since: now)
        tile.capture(front: nil)
        tile.view.showDone(reduceMotion: Self.reduceMotion)
    }

    private func stopped(_ key: SessionKey, at now: ContinuousClock.Instant) {
        guard let tile = tiles[key] else {
            forget(key)
            return
        }
        if case .stopped = agents[key]?.phase { return }
        agents[key]?.phase = .stopped(since: now)
        tile.capture(front: nil)
        tile.view.showStopped()
    }

    private func forget(_ key: SessionKey) {
        agents[key] = nil
        recency.removeAll { $0 == key }
    }

    // Looking at the screen.

    private func startLooking() {
        guard timer == nil else { return }
        let timer = Timer(
            timeInterval: Timing.liveViewLook.timeInterval, target: self, selector: #selector(look), userInfo: nil,
            repeats: true)
        timer.tolerance = Timing.liveViewLook.timeInterval / 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func look() {
        let now = ContinuousClock.now
        for (key, followed) in agents {
            switch followed.phase {
            case .done(let since) where now - since >= Timing.liveViewDone: forget(key)
            case .stopped(let since) where now - since >= Timing.liveViewStopped: forget(key)
            case .working, .done, .stopped: break
            }
        }
        if agents.values.contains(where: { $0.phase == .working && !$0.hiddenByUser }) {
            canSee = CGPreflightScreenCaptureAccess()
            if canSee {
                let onScreen = WindowList.onScreen()
                let displays = WindowList.displays()
                let pointer = CGEvent(source: nil)?.location
                let inUse = pointer.flatMap { point in displays.first { $0.contains(point) } }
                let visible = inUse.map { [$0] } ?? displays
                let own = Self.ownProcesses()
                for (key, followed) in agents where followed.phase == .working && !followed.hiddenByUser {
                    judge(key, followed, at: now, onScreen: onScreen, displays: visible, own: own)
                }
            }
        }
        reconcile()
        if tiles.isEmpty && !agents.values.contains(where: { $0.phase == .working && !$0.hiddenByUser }) {
            timer?.invalidate()
            timer = nil
        }
    }

    private func judge(
        _ key: SessionKey, _ followed: Followed, at now: ContinuousClock.Instant, onScreen: [ListedWindow],
        displays: [CGRect], own: Set<Int32>
    ) {
        var followed = followed
        let window = followed.working.window
        let ownSize = WindowList.ownSize(window.number)
        let exists = onScreen.contains { $0.number == window.number } || WindowList.exists(window.number)
        let sight = WindowSight.of(
            window.number, ownSize: ownSize, onScreen: onScreen, exists: exists, displays: displays, ignoring: own)
        guard sight != .gone else {
            // The window closed under the agent; its next action will name another.
            retireTile(key)
            forget(key)
            return
        }
        if sight.hidden != followed.sight.hidden { followed.sightSince = now }
        if sight == .away && followed.sight != .away { learnWhereAway(key, window: window) }
        followed.sight = sight
        if sight.hidden && now - followed.sightSince >= Timing.liveViewDwell { followed.previewStarted = true }
        agents[key] = followed
        if let tile = tiles[key] {
            let previousSize = tile.cardSize
            tile.update(followed.working, ownSize: ownSize)
            if tile.cardSize != previousSize { animate() }
            tile.away(sight, place: followed.place)
        }
    }

    /// Asks the window's app whether it is hidden, or the window in the Dock or on another
    /// desktop, for the tile's placeholder. The window server can't tell them apart.
    private func learnWhereAway(_ key: SessionKey, window: Window) {
        Task { [weak self] in
            let place = await WindowRaise.whereAway(pid: window.pid, number: window.number)
            guard let self, self.agents[key]?.working.window == window, self.agents[key]?.sight == .away else {
                return
            }
            self.agents[key]?.place = place
            self.tiles[key]?.away(.away, place: place)
        }
    }

    /// Our own windows (the tiles) and those of our child processes (the agent cursor) never hide
    /// an agent's window from the user in a way the live view should answer.
    private static func ownProcesses() -> Set<Int32> {
        let me = getpid()
        var children = [pid_t](repeating: 0, count: 64)
        let count = proc_listchildpids(me, &children, Int32(children.count * MemoryLayout<pid_t>.size))
        return Set([me] + children.prefix(max(0, min(Int(count), children.count))))
    }

    // Tiles.

    private func shows(_ key: SessionKey) -> Bool {
        if asking[key] != nil { return agents[key] != nil }
        guard canSee, let followed = agents[key] else { return false }
        switch followed.phase {
        case .working: return followed.previewStarted && !followed.hiddenByUser
        case .done, .stopped: return tiles[key] != nil
        }
    }

    var screenAccess = true {
        didSet { if oldValue != screenAccess { reconcile() } }
    }

    private func retireTile(_ key: SessionKey) {
        guard let tile = tiles.removeValue(forKey: key) else { return }
        tile.leave(reduceMotion: Self.reduceMotion)
        if Log.timingEnabled { Log.timing.info("Presence tile retired") }
    }

    private func reconcile() {
        let asked = recency.filter { asking[$0] != nil && shows($0) }
        let others = screenAccess ? recency.filter { asking[$0] == nil && shows($0) } : []
        let wanted = Array((asked + others).prefix(StackLayout.visibleTiles))
        for key in tiles.keys where !wanted.contains(key) {
            retireTile(key)
        }
        let previousArea = area
        if drag == nil {
            if tiles.isEmpty || !NSScreen.screens.contains(where: { $0.visibleFrame == area }) {
                placedByUser = false
            }
            if !placedByUser { area = wanted.isEmpty ? nil : Self.activeArea() }
        }
        let previous = stack
        // While the user holds the stack, a new action does not shuffle it under their pointer.
        stack =
            drag == nil
            ? wanted : stack.filter(wanted.contains) + wanted.filter { !stack.contains($0) }
        for (index, key) in stack.enumerated() where tiles[key] == nil {
            guard let followed = agents[key] else { continue }
            let size = LiveTile.cardSize(for: WindowList.ownSize(followed.working.window.number))
            let tile = LiveTile(
                followed.working, ownSize: WindowList.ownSize(followed.working.window.number),
                at: restOrigin(index, size: size), pointer: pointer(for: key),
                stop: { [weak self] in self?.stopPressed(key) }, hide: { [weak self] in self?.hidePressed(key) })
            tiles[key] = tile
            tile.arrive(reduceMotion: Self.reduceMotion)
            if Log.timingEnabled { Log.timing.info("Presence tile started") }
        }
        for (index, key) in stack.enumerated() {
            guard let tile = tiles[key], let followed = agents[key] else { continue }
            let size = tile.cardSize
            tile.ask(asking[key], actions: askActions)
            if tile.cardSize != size { animate() }
            let captures =
                followed.phase == .working && !(followed.sight == .away && followed.place == .dock)
                && tile.panel.isVisible
            tile.capture(front: captures ? index == 0 : nil)
        }
        if stack != previous {
            // The front tile is ordered last, so it lies on top.
            for key in stack.reversed() { tiles[key]?.panel.orderFrontRegardless() }
        }
        if stack != previous || area != previousArea { animate() }
    }

    private func restOrigin(_ index: Int, size: CGSize) -> CGPoint {
        let area = area ?? Self.activeArea()
        return StackLayout.frame(index: index, size: size, corner: corner, in: area).origin
    }

    /// The pointer identifies the display in use even when this app has no key window.
    private static func activeArea() -> CGRect {
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) }
        return (screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1_440, height: 900)
    }

    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // The pointer on a tile.

    private func pointer(for key: SessionKey) -> TileView.Pointer {
        TileView.Pointer(
            down: { [weak self] point in self?.pressed(key, at: point) },
            dragged: { [weak self] point in self?.dragged(to: point) },
            up: { [weak self] point in self?.released(at: point) })
    }

    private func pressed(_ key: SessionKey, at point: CGPoint) {
        guard let tile = tiles[key] else { return }
        let origin = tile.spring.position
        drag = Drag(
            session: key, grab: CGVector(dx: point.x - origin.x, dy: point.y - origin.y), start: point,
            pointer: point, time: CACurrentMediaTime())
    }

    private func dragged(to point: CGPoint) {
        guard var drag else { return }
        let now = CACurrentMediaTime()
        let dt = max(now - drag.time, 1.0 / 240)
        // Smoothed, so the last jittery event before release does not decide the throw.
        drag.velocity = CGVector(
            dx: 0.7 * drag.velocity.dx + 0.3 * (point.x - drag.pointer.x) / dt,
            dy: 0.7 * drag.velocity.dy + 0.3 * (point.y - drag.pointer.y) / dt)
        drag.pointer = point
        drag.time = now
        if hypot(point.x - drag.start.x, point.y - drag.start.y) >= Self.dragDistance { drag.moved = true }
        self.drag = drag
        animate()
    }

    private func released(at point: CGPoint) {
        guard let drag, let tile = tiles[drag.session] else {
            self.drag = nil
            return
        }
        self.drag = nil
        guard drag.moved else {
            clicked(drag.session)
            return
        }
        let center = CGPoint(
            x: tile.spring.position.x + tile.cardSize.width / 2, y: tile.spring.position.y + tile.cardSize.height / 2)
        tile.spring.velocity = drag.velocity
        if let (corner, area) = StackLayout.corner(
            releasedAt: center, velocity: drag.velocity, areas: NSScreen.screens.map(\.visibleFrame))
        {
            self.corner = corner
            self.area = area
            placedByUser = true
            UserDefaults.standard.set(corner.rawValue, forKey: Self.cornerKey)
        }
        reconcile()
        animate()
    }

    /// A click on the front tile brings its window in front: that is the user taking over, so the
    /// agent waits for them as it does whenever they use its app. A click on a tile behind brings
    /// that tile to the front.
    private func clicked(_ key: SessionKey) {
        // An asking tile answers only through its buttons: a stray click must not open the window
        // without the person's turn starting.
        if asking[key] != nil { return }
        guard stack.first == key else {
            recency.removeAll { $0 == key }
            recency.insert(key, at: 0)
            reconcile()
            return
        }
        guard let window = agents[key]?.working.window else { return }
        Task {
            let found = await WindowRaise.raise(pid: window.pid, number: window.number)
            if !found { Log.ui.notice("Live view: the window to bring forward was not found") }
        }
    }

    private func stopPressed(_ key: SessionKey) {
        stop(key)
        stopped(key, at: .now)
    }

    private func hidePressed(_ key: SessionKey) {
        agents[key]?.hiddenByUser = true
        reconcile()
    }

    // Motion.

    private func animate() {
        guard link == nil, !tiles.isEmpty, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let link = screen.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        lastFrame = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        let seconds = lastFrame.map { link.timestamp - $0 } ?? 1.0 / 120
        lastFrame = link.timestamp
        let held = drag.flatMap { drag in drag.moved ? drag : nil }
        let heldIndex = held.flatMap { stack.firstIndex(of: $0.session) }
        var offset = CGVector.zero
        if let held, let heldIndex, let tile = tiles[held.session] {
            let rest = restOrigin(heldIndex, size: tile.cardSize)
            tile.spring.position = CGPoint(x: held.pointer.x - held.grab.dx, y: held.pointer.y - held.grab.dy)
            tile.spring.velocity = held.velocity
            tile.place(tile.spring.position)
            offset = CGVector(dx: tile.spring.position.x - rest.x, dy: tile.spring.position.y - rest.y)
        }
        var resting = held == nil
        for (index, key) in stack.enumerated() where key != held?.session {
            guard let tile = tiles[key] else { continue }
            let rest = restOrigin(index, size: tile.cardSize)
            let target = CGPoint(x: rest.x + offset.dx, y: rest.y + offset.dy)
            let feel = heldIndex.map { TileSpring.Feel.trailing(depth: abs(index - $0)) } ?? .settle
            tile.spring.advance(toward: target, feel: feel, seconds: seconds)
            if tile.spring.rests(at: target) {
                tile.spring = TileSpring(position: target)
            } else {
                resting = false
            }
            tile.place(tile.spring.position)
        }
        if tiles.isEmpty || (resting && drag == nil) {
            link.invalidate()
            self.link = nil
        }
    }
}
