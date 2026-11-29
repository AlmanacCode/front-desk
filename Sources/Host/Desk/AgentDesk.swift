// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import ApplicationServices
import Core
import Foundation
import Wire

/// The agent desk: displays only software can see, where the windows agents open go instead of the
/// person's screens. A development-build experiment, off unless turned on:
///
///     defaults write com.usealmanac.computeruse.dev AgentDesk -bool true
///
/// and read at launch. While an agent works, the desk keeps one virtual display parked at a corner
/// of the person's displays; with Stage Manager on, each app the agent works in gets a display of
/// its own (at most three), because a second app on one display pushes the first into that
/// display's strip, where only Accessibility reaches it. The windows an agent opens are caught as
/// they appear (`WindowCatch`); the agents' browser opens its windows there itself (`DeskBrowser`).
/// The live view already shows any window the person can't see, these included.
@MainActor
final class AgentDesk {
    /// Development builds only, and only when asked for.
    static var requested: Bool {
        Bundle.main.bundleIdentifier?.hasSuffix(".dev") == true && UserDefaults.standard.bool(forKey: "AgentDesk")
    }

    private let holderExecutable: URL
    private let browserProfile: URL
    private var holders: [Int: DeskHolder] = [:]
    private var frames: [Int: DeskFrame] = [:]
    /// When each desk display came up, to let the Mac settle after it.
    private var readySince: [Int: ContinuousClock.Instant] = [:]
    private var starting: [Int: Task<DeskFrame?, Never>] = [:]
    /// The desk display each app's windows go to.
    private var slotOfApp: [Int32: Int] = [:]
    private var lastUse: [Int: ContinuousClock.Instant] = [:]
    /// Windows the catch put on the desk, by window number.
    private var caught: [Int: Int32] = [:]
    private var browser: DeskBrowser?
    private var browserStart: Task<DeskBrowser?, Never>?
    /// After a desk display had to go because the person's arrangement changed, no new one until
    /// then: making displays again and again would keep disturbing their screens.
    private var refusedUntil: ContinuousClock.Instant?
    private var working = false
    /// Desk displays past this one did not come up; their apps share the ones that did.
    private var slotLimit = DeskPlan.maximumDisplays
    private var idleCheck: Task<Void, Never>?
    private(set) var catcher: WindowCatch?

    init(holderExecutable: URL, browserProfile: URL, personInput: @escaping @Sendable (Int32) -> UserInput?) {
        self.holderExecutable = holderExecutable
        self.browserProfile = browserProfile
        catcher = WindowCatch(
            personInput: personInput,
            onCatch: { caught in Task { @MainActor [weak self] in self?.took(caught) } })
    }

    /// The desk needs separate Spaces per display: with one Space across every display, a desktop
    /// switch would take the agents' windows away with it.
    private var usable: Bool {
        guard UserDefaults(suiteName: "com.apple.spaces")?.bool(forKey: "spans-displays") != true else { return false }
        if let refusedUntil, ContinuousClock.now < refusedUntil { return false }
        return true
    }

    private var stageManager: Bool {
        UserDefaults(suiteName: "com.apple.WindowManager")?.bool(forKey: "GloballyEnabled") == true
    }

    // What the engine wrapper says.

    /// Before an agent's input reaches the app: its desk display is up, the Mac has settled after
    /// it, and the catch watches the app.
    func willAct(on pid: Int32) async {
        guard usable, pid != getpid(), let catcher, let frame = await settled(slot(for: pid)) else { return }
        await catcher.watch(pid, target: frame)
        catcher.agentActs(on: pid)
    }

    /// After the input: a window it opens can take a moment to show.
    func didAct(on pid: Int32) {
        catcher?.agentActs(on: pid)
    }

    /// Before an agent opens an app, the desk is up, so the app's first windows can go there.
    func willOpen() async {
        guard usable else { return }
        _ = await ensure(0)
    }

    /// After an agent opened an app: its first windows are the agent's, those it already shows too.
    func opened(_ app: App) async {
        guard usable, let frame = await settled(slot(for: app.pid)), let catcher else { return }
        await catcher.watch(app.pid, target: frame)
        catcher.opened(app.pid)
        await sweep(app.pid, to: frame)
    }

    /// The desk's own instance of an app, used in place of the person's: the agents' browser.
    /// Nil for every other app. With the desk on, an agent never gets the person's browser: when
    /// the agents' one can't start, the call fails and says so.
    func ownInstance(of app: App) async throws -> App? {
        guard app.bundleID == DeskBrowser.bundleID else { return nil }
        if let browser, browser.isRunning { return browser.app }
        let task = browserStart ?? Task { await self.startBrowser() }
        browserStart = task
        let started = await task.value
        browserStart = nil
        guard let started else { throw CallError.ownInstanceUnavailable(app: app.name) }
        return started.app
    }

    /// Before any call reads or acts on an app: adding a display makes macOS reconfigure every
    /// display and every app redraw for it, and an app busy with that does not answer. So the first
    /// desk display comes up, and the Mac settles, before a call reaches any app.
    ///
    /// With Stage Manager on, the second display comes up at the same time: a display made in the
    /// middle of an agent's work stalled the app it was about to act in.
    func prepared() async {
        guard usable else { return }
        _ = await settled(0)
        if stageManager, slotLimit > 1 { _ = await settled(1) }
    }

    /// Desk display `slot` once it is up and the Mac has settled after it.
    private func settled(_ slot: Int) async -> DeskFrame? {
        guard let frame = await ensure(slot, within: DeskTiming.displayUp) else { return nil }
        if let since = readySince[slot], ContinuousClock.now < since + DeskTiming.settle {
            do {
                try await Task.sleep(until: since + DeskTiming.settle)
            } catch {
                return frame
            }
        }
        return frame
    }

    private func startBrowser() async -> DeskBrowser? {
        guard usable else { return nil }
        if let browser {
            await browser.quit()
            self.browser = nil
        }
        var slot = stageManager ? freeSlot() : 0
        // Settled first: Chrome drops its window position when displays change while it starts.
        var frame = await settled(slot)
        if frame == nil, slot > 0 {
            // Its own display did not come up: the browser shares the first.
            slot = 0
            frame = await settled(0)
        }
        guard let frame else { return nil }
        guard let started = await DeskBrowser.start(profile: browserProfile, desk: frame) else {
            Log.desk.error("The agents' browser did not open on the desk")
            return nil
        }
        browser = started
        slotOfApp[started.app.pid] = slot
        lastUse[slot] = .now
        await catcher?.watch(started.app.pid, target: frame, everyWindow: true)
        Log.desk.notice("The agents' browser is open on desk display \(slot, privacy: .public)")
        return started
    }

    // Sessions.

    func apply(_ event: SessionEvent) {
        guard case .working(let sessions) = event else { return }
        working = !sessions.isEmpty
        idleCheck?.cancel()
        // An agent took an app: the first desk display comes up now, while the agent reads, so its
        // first input does not wait for it.
        if working, usable, frames[0] == nil, starting[0] == nil { Task { _ = await self.ensure(0) } }
        guard !working, !holders.isEmpty else { return }
        idleCheck = Task { [weak self] in
            do {
                try await Task.sleep(for: DeskTiming.idle)
            } catch {
                return
            }
            await self?.letGoIfIdle()
        }
    }

    /// With no agent working: the agents' browser quits, and the desk goes once no window the
    /// agents opened is left on it. Windows left there wait for the person, as results do.
    private func letGoIfIdle() async {
        guard !working else { return }
        if let browser {
            await browser.quit()
            self.browser = nil
        }
        guard windowsOnDesk().isEmpty else { return }
        release()
    }

    // Displays.

    /// The display the app's windows go to. Without Stage Manager every app shares desk 0; with it,
    /// each app gets one of its own while there are free ones.
    private func slot(for pid: Int32) -> Int {
        let slot = slotOfApp[pid] ?? (stageManager ? freeSlot() : 0)
        slotOfApp[pid] = slot
        lastUse[slot] = .now
        return slot
    }

    /// The lowest desk display no app uses; with all of them taken, the one used longest ago.
    private func freeSlot() -> Int {
        let taken = Set(slotOfApp.values)
        if let free = (0..<slotLimit).first(where: { !taken.contains($0) }) { return free }
        var oldest = 0
        for slot in 0..<slotLimit {
            if let used = lastUse[slot], let then = lastUse[oldest], used < then { oldest = slot }
        }
        return oldest
    }

    /// Desk display `slot`, waiting at most `limit` for one still coming up; it keeps coming up.
    private func ensure(_ slot: Int, within limit: Duration) async -> DeskFrame? {
        if let frame = frames[slot] { return frame }
        let first = FirstAnswer<DeskFrame?>()
        return await withCheckedContinuation { continuation in
            first.continuation = continuation
            Task { first.give(await self.ensure(slot)) }
            Task {
                try await Task.sleep(for: limit)
                first.give(nil)
            }
        }
    }

    /// Desk display `slot`, made if it is not up. Displays before it are made first: a desk display
    /// stands beside the one before it, and macOS keeps every display touching another.
    private func ensure(_ slot: Int) async -> DeskFrame? {
        if let frame = frames[slot] { return frame }
        guard slot < slotLimit else { return await ensure(0) }
        if slot > 0, await ensure(slot - 1) == nil { return nil }
        if let task = starting[slot] { return await task.value }
        let task = Task { await self.start(slot) }
        starting[slot] = task
        let frame = await task.value
        starting[slot] = nil
        return frame
    }

    private func start(_ slot: Int) async -> DeskFrame? {
        let holder: DeskHolder
        do {
            holder = try DeskHolder(slot: slot, executable: holderExecutable) { holder, reason in
                Task { @MainActor [weak self] in self?.ended(holder, reason) }
            }
        } catch {
            Log.desk.error("A desk display's holder did not start")
            return nil
        }
        holders[slot] = holder
        let report = await holder.ready(within: DeskTiming.displayUp)
        guard case .ready(_, let frame, _, _) = report else {
            holders[slot] = nil
            await holder.release()
            switch report {
            case .releasing(.personDisplaysChanged), .releasing(.notParked):
                // Making displays again and again would keep disturbing the person's screens.
                refusedUntil = .now + DeskTiming.refusal
            case .releasing(.unavailable):
                refusedUntil = .now + DeskTiming.refusal
            default:
                // This display did not come up; the ones before it serve every app.
                slotLimit = max(1, min(slotLimit, slot))
                if slot == 0 { refusedUntil = .now + DeskTiming.refusal }
            }
            Log.desk.error("Desk display \(slot, privacy: .public) did not come up")
            return nil
        }
        frames[slot] = frame
        readySince[slot] = .now
        return frame
    }

    private func ended(_ holder: DeskHolder, _ reason: DeskRelease) {
        let slot = holder.slot
        // A holder let go earlier may report after a new one took its slot.
        guard holders[slot] === holder else { return }
        holders[slot] = nil
        frames[slot] = nil
        for (pid, used) in slotOfApp where used == slot { slotOfApp[pid] = nil }
        guard reason != .asked else { return }
        // macOS put the display's windows on the person's main display; they stay theirs to use.
        Log.desk.error("A desk display went by itself: \(reason.rawValue, privacy: .public)")
        refusedUntil = .now + DeskTiming.refusal
        release()
    }

    /// Lets every desk display go. Their holders exit, and macOS moves what was on them onto the
    /// person's main display.
    func release() {
        for holder in holders.values { Task { await holder.release() } }
        holders = [:]
        frames = [:]
        slotOfApp = [:]
        caught = [:]
    }

    /// Before the host quits: the agents' browser closes, and every other window the agents opened
    /// comes home before the display goes. Left on a display that goes, macOS puts a window back
    /// on the main display itself, and its app took the front and the person's Stage Manager stage
    /// with it. So each one moves to the main display while the desk is still there and is
    /// minimised at once: it waits in the Dock, or in Stage Manager's strip, not over their work.
    func quit() async {
        if let browser {
            await browser.quit()
            self.browser = nil
        }
        let windows = windowsOnDesk()
        if !windows.isEmpty {
            let home = CGDisplayBounds(CGMainDisplayID())
            await AppReader.onQueue {
                for (index, (number, pid)) in windows.enumerated() {
                    Self.returnHome(number, of: pid, to: home, step: index)
                }
            }
        }
        release()
    }

    // Windows.

    private func took(_ window: WindowCatch.Caught) {
        caught[window.window] = window.pid
        if window.moved {
            Log.desk.notice("Moved a new window onto the desk in \(window.milliseconds, privacy: .public) ms")
        } else {
            Log.desk.notice("A new window opened on the desk, or could not be moved")
        }
    }

    /// The windows the agents opened that are still on a desk display.
    private func windowsOnDesk() -> [(Int, Int32)] {
        let desks = frames.values.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
        guard !desks.isEmpty else { return [] }
        let listed = WindowList.onScreen()
        return caught.compactMap { number, pid in
            guard let window = listed.first(where: { $0.number == number }) else {
                return WindowList.exists(number) ? (number, pid) : nil
            }
            let center = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
            return desks.contains { $0.contains(center) } ? (number, pid) : nil
        }
    }

    /// An app an agent opened may show windows before the catch watched it: those move too.
    private func sweep(_ pid: Int32, to frame: DeskFrame) async {
        let desks = frames.values.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
        let moved = await AppReader.onQueue { [catcher] in
            let read = AppReader.Read()
            let windows: [AXUIElement] = read.attribute(AppReader.application(pid), kAXWindowsAttribute) ?? []
            var numbers: [Int] = []
            for window in windows {
                guard let place = read.roleAndFrame(window), place.role == kAXWindowRole,
                    !desks.contains(where: { $0.contains(CGPoint(x: place.frame.center.x, y: place.frame.center.y)) }),
                    let target = catcher?.placement(for: pid)
                else { continue }
                if WindowCatch.move(window, to: target.origin, within: target.desk), let number = read.id(window) {
                    numbers.append(number)
                }
            }
            return numbers
        }
        for number in moved { caught[number] = pid }
    }

    private nonisolated static func returnHome(_ number: Int, of pid: Int32, to home: CGRect, step: Int) {
        let read = AppReader.Read()
        let windows: [AXUIElement] = read.attribute(AppReader.application(pid), kAXWindowsAttribute) ?? []
        guard let window = windows.first(where: { read.id($0) == number }), read.limit(window) else { return }
        var origin = CGPoint(x: home.minX + 60 + Double(step) * 28, y: home.minY + 60 + Double(step) * 28)
        if let point = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, point)
        }
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
    }
}

/// The first of two answers, for a wait with a time limit.
@MainActor
private final class FirstAnswer<Value: Sendable> {
    var continuation: CheckedContinuation<Value, Never>?

    func give(_ value: Value) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}
