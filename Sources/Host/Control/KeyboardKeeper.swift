// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire
import os

/// The one owner of "your keyboard stays yours" in the host.
///
/// Calls read the keyboard around every input through it (`Call.keepingKeyboard`) and ask it to
/// give the keyboard back when an input moved it. No input is ever sent with its app in front
/// (D28), so there is no moment in front to watch. It owns the two releases that must work even
/// when a call, the engine or the host's concurrency is stuck:
///
/// - **A key press into an app an agent used.** The activity tap reports every key press of the
///   person's with the process it goes to. One that goes to an app an agent sent input to (or a
///   panel that app started) while that app is not in front means the keyboard was taken: it is
///   given back, and the agents holding that app wait.
/// - **Stop.** Ends every call in flight, and gives the keyboard back.
///
/// Lock-guarded rather than an actor: the tap reports from its own thread, which must never wait.
final class KeyboardKeeper: Sendable {
    /// What the keeper reads and does on the Mac, so tests can stand in for it.
    struct Senses: Sendable {
        /// Where the keyboard is now; may block briefly, so it runs on the keeper's queue.
        var read: @Sendable () -> KeyboardFocus
        /// Asks the person's app to take activation back, its key window only.
        var activate: @Sendable (Int32) -> Void
        /// Makes the person's window key again through the engine, without raising other windows.
        var throughEngine: @Sendable (Int32, Int?) async -> Void
        /// Ends the engine's calls in flight.
        var cancelEngine: @Sendable () async -> Void
        /// The app macOS holds responsible for a process (a panel service's app).
        var responsible: @Sendable (Int32) -> Int32?
        /// Whether the window server's key focus can be read.
        var readsKeyFocus: Bool
    }

    /// What the keeper did, for the menu and the sessions.
    struct Report: Sendable, Equatable {
        let why: KeyboardReturn
        /// Whether a fresh reading showed the keyboard with the person's app afterwards.
        let returned: Bool
        /// The processes it was taken by or given back from.
        let from: Set<Int32>
    }

    private struct State {
        var returns = 0
        var lastReturn: KeyboardReturn?
        /// Processes agents sent input to, until when they stay watched.
        var watched: [Int32: ContinuousClock.Instant] = [:]
        /// A check after the person's key press is queued; more presses meanwhile add nothing.
        var checking = false
    }

    private let senses: Senses
    private let shield: FocusShield?
    private let onReport: @Sendable (Report) -> Void
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let queue = DispatchQueue(label: "keyboard keeper", qos: .userInteractive)

    init(senses: Senses, shield: FocusShield? = nil, onReport: @escaping @Sendable (Report) -> Void) {
        self.senses = senses
        self.shield = shield
        self.onReport = onReport
    }

    /// The keyboard for one call, through `MacAccess`.
    var keyboard: Keyboard {
        Keyboard(
            before: { [self] targets in await before(targets) }, now: { [self] in await now() },
            giveBack: { [self] to, why in await giveBack(to: to, why) },
            reachesRemotePanel: { pid, window in
                await AppReader.onQueue { KeyboardReading.reachesRemotePanel(pid, window: window) }
            })
    }

    /// What `computer doctor` says, read now. "Yours" needs this reading of the window server's
    /// holder: a holder macOS did not give is not evidence that the keyboard is with the front app.
    func state() async -> KeyboardState {
        let focus = await now()
        if !focus.isWithFront { return .elsewhere }
        return senses.readsKeyFocus && focus.holder != nil ? .yours : .partlyWatched
    }

    func before(_ targets: Set<Int32>) async -> KeyboardFocus {
        let until = ContinuousClock.now + Timing.keyboardWatch
        state.withLock { state in
            for pid in targets { state.watched[pid] = until }
        }
        shield?.watch(targets, until: until)
        return await now()
    }

    /// Whether an agent sent input to `pid` within the last `Timing.keyboardWatch`.
    func agentUsed(_ pid: Int32) -> Bool {
        let now = ContinuousClock.now
        return state.withLock { $0.watched[pid].map { $0 > now } ?? false }
    }

    /// When an agent last sent input to any app, if that was within `Timing.keyboardWatch`.
    func lastAgentInput() -> ContinuousClock.Instant? {
        let now = ContinuousClock.now
        return state.withLock { $0.watched.values.max() }.flatMap { $0 > now ? $0 - Timing.keyboardWatch : nil }
    }

    func now() async -> KeyboardFocus {
        var focus = await onQueue(senses.read)
        (focus.returns, focus.lastReturn) = state.withLock { ($0.returns, $0.lastReturn) }
        return focus
    }

    /// Gives the keyboard back to `to`'s app and window: first by asking the app to take
    /// activation back, then through the engine, which makes the window key without raising the
    /// app's other windows (that is what brings back a keyboard a hidden panel took while the app
    /// stayed in front). Stops at the first reading that shows the keyboard there.
    func giveBack(to: KeyboardFocus, _ why: KeyboardReturn) async -> Bool {
        guard let person = to.front else { return false }
        let taken = await now()
        if why != .input { count(why) }
        var returned = taken.front == person && taken.isWithFront && (to.window == nil || taken.window == to.window)
        let deadline = ContinuousClock.now + Timing.keyboardGiveBack
        // Activation answers within a frame or two when it works at all; the engine gets the rest.
        if taken.front != person || !taken.isWithFront {
            await onQueue { [senses] in senses.activate(person) }
            returned = await settled(on: person, window: to.window, until: .now + Timing.keyboardGiveBack / 4)
        }
        if !returned {
            await senses.throughEngine(person, to.window)
            returned = await settled(on: person, window: to.window, until: deadline)
        }
        var from = Set([taken.holder, taken.focusedElement].compactMap { $0 }).subtracting([person])
        from.formUnion(from.compactMap(senses.responsible))
        Log.ui.notice(
            "Gave the user's keyboard back to process \(person, privacy: .public) (\(why.rawValue, privacy: .public)): \(returned ? "back" : "still elsewhere", privacy: .public)"
        )
        onReport(Report(why: why, returned: returned, from: from))
        return returned
    }

    /// An app came to the front by itself after an agent's input (`FrontKeeper`): the person's app
    /// takes the front and keyboard back at once, before anything is read, because the app that came
    /// forward may be too busy (finishing its launch) to answer a reading for up to a second. The
    /// return is counted like any other, so a call in flight ends with `keyboard_returned`.
    func takeFrontBack(to person: Int32, from taker: Int32) async -> Bool {
        count(.input)
        senses.activate(person)
        var returned = await settled(on: person, window: nil, until: .now + Timing.keyboardGiveBack / 4)
        if !returned {
            await senses.throughEngine(person, nil)
            returned = await settled(on: person, window: nil, until: .now + Timing.keyboardGiveBack)
        }
        Log.ui.notice(
            "Gave the user's app the front back from process \(taker, privacy: .public): \(returned ? "back" : "still elsewhere", privacy: .public)"
        )
        onReport(Report(why: .input, returned: returned, from: [taker]))
        return returned
    }

    /// The person pressed a key (`typing`) or clicked, and the event goes to `target`. Runs on the
    /// activity tap's thread: it only looks at the state and queues the work.
    func personActed(typing: Bool, target: Int32) {
        let now = ContinuousClock.now
        // A process lookup, a few microseconds: only a key press into an app an agent used, or a
        // panel it started, is worth a reading.
        let app = typing ? senses.responsible(target) : nil
        let check = state.withLock { state -> Bool in
            state.watched = state.watched.filter { $0.value > now }
            let intoAgentsApp = state.watched[target] != nil || app.map { state.watched[$0] != nil } == true
            guard typing, intoAgentsApp, !state.checking else { return false }
            state.checking = true
            return true
        }
        if check {
            queue.async { [self] in checkAfterPress(target) }
        }
    }

    /// Stop: ends every call in flight, and gives the keyboard back to the app in front if it is
    /// anywhere else.
    func stop() {
        shield?.clearWatched()
        queue.async { [self] in
            Task {
                await senses.cancelEngine()
                let focus = await now()
                if !focus.isWithFront { _ = await giveBack(to: focus, .stop) }
            }
        }
    }

    /// Stop for one agent: gives the keyboard back to the app in front if it is anywhere else.
    /// Other agents' calls go on.
    func release() {
        queue.async { [self] in
            Task {
                let focus = await now()
                if !focus.isWithFront { _ = await giveBack(to: focus, .stop) }
            }
        }
    }

    /// After the person's key press into `target`: if it went to an app an agent used, or a panel
    /// such an app started, while that app is not in front, their keyboard was taken.
    private func checkAfterPress(_ target: Int32) {
        let focus = senses.read()
        let watched = state.withLock { state in
            state.checking = false
            return Set(state.watched.keys)
        }
        // The event names where the key went; the window server's holder says the same a moment later.
        guard let front = focus.front, let owner = target > 0 ? target : focus.owner, owner != front else { return }
        let taker = watched.contains(owner) || senses.responsible(owner).map(watched.contains) == true
        guard taker else { return }
        Task { [self] in _ = await giveBack(to: focus, .personActed) }
    }

    private func count(_ why: KeyboardReturn) {
        state.withLock { state in
            state.returns += 1
            state.lastReturn = why
        }
    }

    private func settled(on person: Int32, window: Int?, until deadline: ContinuousClock.Instant) async -> Bool {
        while true {
            do {
                try await Task.sleep(for: Timing.keyboardSettle)
            } catch {
                return false
            }
            let focus = await onQueue(senses.read)
            if focus.front == person && focus.isWithFront && (window == nil || focus.window == window) { return true }
            if ContinuousClock.now >= deadline { return false }
        }
    }

    private func onQueue<Value: Sendable>(_ body: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: body()) }
        }
    }
}
