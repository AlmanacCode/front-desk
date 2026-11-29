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
/// key press of theirs, `KeyboardKeeper` gives them the front and keyboard back as for any input
/// that took the keyboard, so a call in flight ends with `keyboard_returned` and that app's keys
/// are refused from then on. Waiting for the app to settle first, as a call's own keyboard check
/// does, left the person's app behind for up to 2 s.
///
/// The agents' doing: an app an agent sent input to recently (`KeyboardKeeper` keeps those), an app
/// Front Desk opened, or an app that started within `Timing.launchWatch` of an agent's input. Only
/// ordinary apps are put back: a security prompt or another system agent that comes forward stays.
@MainActor
final class FrontKeeper {
    private let keyboard: KeyboardKeeper
    /// The app the person last had in front.
    private var person: NSRunningApplication?
    /// Apps Front Desk opened, until when, and what to do if one comes forward by itself.
    private var opened: [Int32: (until: ContinuousClock.Instant, cameForward: () -> Void)] = [:]
    /// Apps that started soon after an agent's input, until when they count as its doing.
    private var started: [Int32: ContinuousClock.Instant] = [:]
    /// Apps Front Desk itself is bringing forward because the person asked, until when.
    private var expected: [Int32: ContinuousClock.Instant] = [:]
    private var observers: [any NSObjectProtocol] = []

    init(keyboard: KeyboardKeeper) {
        self.keyboard = keyboard
    }

    func start() {
        guard observers.isEmpty else { return }
        person = NSWorkspace.shared.frontmostApplication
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
        observers.append(
            center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) {
                [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                    return
                }
                MainActor.assumeIsolated { self?.didStart(app) }
            })
    }

    /// Front Desk just opened `pid`: if it comes forward by itself within `Timing.launchWatch`, the
    /// person's app gets the front back and `cameForward` runs.
    func opened(_ pid: Int32, cameForward: @escaping () -> Void) {
        opened[pid] = (.now + Timing.launchWatch, cameForward)
    }

    /// Front Desk is bringing `pid` forward because the person asked (an ask they said yes to, or
    /// handing them back to their app afterwards): that activation is theirs.
    func expect(_ pid: Int32) {
        expected[pid] = .now + Timing.ownActivation
    }

    private func didStart(_ app: NSRunningApplication) {
        guard let input = keyboard.lastAgentInput(), ContinuousClock.now - input < Timing.launchWatch else { return }
        started[app.processIdentifier] = .now + Timing.launchWatch
    }

    private func cameForward(_ app: NSRunningApplication, taker: FrontTaker) {
        let now = ContinuousClock.now
        opened = opened.filter { $0.value.until > now }
        started = started.filter { $0.value > now }
        expected = expected.filter { $0.value > now }
        let pid = app.processIdentifier
        let agents = opened[pid] != nil || started[pid] != nil || keyboard.agentUsed(pid)
        let taker = expected.removeValue(forKey: pid) != nil ? .person : taker
        switch Self.response(agents: agents, taker: taker, ordinary: app.activationPolicy == .regular) {
        case .personsChoice:
            person = app
            return
        case .leave:
            return
        case .giveBack:
            break
        }
        guard let person, !person.isTerminated, person != app else { return }
        opened.removeValue(forKey: pid)?.cameForward()
        Log.ui.error(
            "An app an agent used came to the front by itself; giving the user's app the front back")
        let keyboard = keyboard
        let to = KeyboardFocus(front: person.processIdentifier)
        Task { _ = await keyboard.giveBack(to: to, .input) }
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
