// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core

/// The one owner of "the person's front app stays theirs".
///
/// Front Desk never brings an app forward, but an app can bring itself forward because of what an
/// agent did: a browser that comes forward for a new tab, an app Front Desk opened, an app another
/// app started on an agent's click. The window server lets an app the person has used take the
/// front whenever it asks, so nothing outside the app can stop it. What can be done is to put the
/// person's app back before they notice: the moment such an app comes forward without a click or
/// key press of theirs, `KeyboardKeeper` gives them the front and keyboard back, counted as for any
/// input that took the keyboard, so a call in flight ends with `keyboard_returned` and that app's
/// keys are refused from then on. Waiting for the app to settle first, as a call's own keyboard
/// check does, left the person's app behind for up to 2 s.
///
/// The agents' doing: an app an agent sent input to recently (`KeyboardKeeper` keeps those), an app
/// Front Desk opened, or an app that started within `Timing.launchWatch` while an agent was at
/// work. Only ordinary apps are put back: a security prompt or another system agent that comes
/// forward stays. With no ordinary app of the person's in front there is nothing to put back.
@MainActor
final class FrontKeeper {
    private let keyboard: KeyboardKeeper
    private let shield: FocusShield?
    /// The ordinary app the person last had in front. Nil while none is (only the login window, say):
    /// then any app may take the front, and there is nothing of theirs to put back.
    private var person: NSRunningApplication?
    /// Apps Front Desk opened, until when, and what to do if one comes forward by itself.
    private var opened: [Int32: (until: ContinuousClock.Instant, cameForward: () -> Void)] = [:]
    /// An app can activate before NSWorkspace returns its PID. Match only a
    /// newly launched copy of the requested bundle, then confirm the PID.
    struct Launch {
        let url: URL
        let start: Date
        var tookFront: Int32?

        func matches(_ bundle: URL?, launched: Date?, now: Date) -> Bool {
            guard let launched, launched >= start, launched <= now,
                now.timeIntervalSince(start) < Timing.launchWatch.timeInterval
            else { return false }
            return bundle?.standardizedFileURL == url.standardizedFileURL
        }
    }
    private var launching: [UUID: Launch] = [:]
    /// Apps Front Desk itself is bringing forward because the person asked, until when.
    private var expected: [Int32: ContinuousClock.Instant] = [:]
    private var observers: [any NSObjectProtocol] = []

    init(keyboard: KeyboardKeeper, shield: FocusShield? = nil) {
        self.keyboard = keyboard
        self.shield = shield
    }

    func start() {
        guard observers.isEmpty else { return }
        person = NSWorkspace.shared.frontmostApplication.flatMap { $0.activationPolicy == .regular ? $0 : nil }
        shield?.setFrontApp(person?.processIdentifier)
        let center = NSWorkspace.shared.notificationCenter
        observers.append(
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) {
                [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                    return
                }
                let taker = FrontTaker.of(sinceClick: Self.sinceClick(), sinceKey: Self.sinceKey())
                MainActor.assumeIsolated { self?.cameForward(app, taker: taker) }
            })
    }

    func beginOpening(_ url: URL) -> UUID {
        let token = UUID()
        launching[token] = Launch(url: url, start: Date())
        return token
    }

    func cancelOpening(_ token: UUID) {
        launching.removeValue(forKey: token)
    }

    func opened(_ pid: Int32, token: UUID, cameForward: @escaping () -> Void) {
        if launching.removeValue(forKey: token)?.tookFront == pid {
            cameForward()
        } else {
            opened[pid] = (.now + Timing.launchWatch, cameForward)
        }
    }

    /// Front Desk is bringing `pid` forward because the person asked (an ask they said yes to, or
    /// handing them back to their app afterwards): that activation is theirs.
    func expect(_ pid: Int32) {
        expected[pid] = .now + Timing.ownActivation
    }

    private func cameForward(_ app: NSRunningApplication, taker: FrontTaker) {
        let now = ContinuousClock.now
        opened = opened.filter { $0.value.until > now }
        expected = expected.filter { $0.value > now }
        let pid = app.processIdentifier
        // macOS says an app finished launching only after it may already have taken the front, so
        // its own launch date is read instead: one that started while an agent was at work.
        let startedMeanwhile =
            keyboard.lastAgentInput() != nil
            && app.launchDate.map { Date().timeIntervalSince($0) < Timing.launchWatch.timeInterval } == true
        let early = launching.filter { $0.value.matches(app.bundleURL, launched: app.launchDate, now: Date()) }
        let agents = opened[pid] != nil || !early.isEmpty || startedMeanwhile || keyboard.agentUsed(pid)
        let taker = expected.removeValue(forKey: pid) != nil ? .person : taker
        let ordinary = app.activationPolicy == .regular
        switch Self.response(agents: agents, taker: taker, ordinary: ordinary) {
        case .personsChoice:
            if ordinary {
                person = app
                shield?.setFrontApp(app.processIdentifier)
            }
            return
        case .leave:
            return
        case .giveBack:
            break
        }
        guard let person, !person.isTerminated, person != app else { return }
        for token in early.keys { launching[token]?.tookFront = pid }
        opened.removeValue(forKey: pid)?.cameForward()
        Log.ui.error(
            "An app an agent used came to the front by itself; giving the user's app the front back")
        let keyboard = keyboard
        let to = person.processIdentifier
        Task { _ = await keyboard.takeFrontBack(to: to, from: pid) }
    }

    enum Response: Equatable {
        /// The person brought it there, or it is no agent's doing: it is now the person's front app.
        case personsChoice
        /// An agent's app took the front by itself: the person's app gets it back.
        case giveBack
        /// A system agent (a security prompt) came forward: it stays.
        case leave
    }

    nonisolated static func response(agents: Bool, taker: FrontTaker, ordinary: Bool) -> Response {
        guard agents, taker == .app else { return .personsChoice }
        return ordinary ? .giveBack : .leave
    }

    /// The person's last mouse button press, by the window server's hardware clock.
    nonisolated private static func sinceClick() -> Duration? {
        let types: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        return types.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min()
            .map { .seconds($0) }
    }

    /// The person's last key press or modifier change.
    nonisolated private static func sinceKey() -> Duration? {
        let types: [CGEventType] = [.keyDown, .flagsChanged]
        return types.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min()
            .map { .seconds($0) }
    }
}
