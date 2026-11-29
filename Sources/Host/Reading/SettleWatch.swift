// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import ApplicationServices
import Core
import Foundation
import Wire

/// Waits for an app's interface to settle, bounded by `Timing.settleCap`. Observing starts
/// before the action, so changes during it count too. Without Accessibility access there are no
/// notifications; the wait is then the quiet period alone.
final class SettleWatch: @unchecked Sendable {
    private let observer: AXObserver?
    private let lastChange: LastChange

    /// The callback runs on the main run loop and the waiter runs on a different executor.
    private final class LastChange {
        private let siblings: Set<AXUIElement>
        private let target: AXUIElement?
        private let lock = NSLock()
        private var schedule = SettleSchedule()
        // Keep bursts bounded even when a provider changes thousands of different controls.
        private static let senderLimit = 16
        private var pending: [AXUIElement: ContinuousClock.Instant] = [:]
        private var windowChanged = false

        init(target: AXUIElement? = nil, siblings: Set<AXUIElement> = []) {
            self.target = target
            self.siblings = siblings
        }

        func record(_ name: String, element: AXUIElement) {
            lock.withLock {
                let time = ContinuousClock.now
                if !windowChanged, !siblings.isEmpty {
                    if name == kAXTitleChangedNotification, siblings.contains(element) { return }
                    if name == kAXValueChangedNotification {
                        // AppKit also changes a text element inside the title bar. Resolve the
                        // sender on the reading queue. Overflow still extends the quiet period.
                        if pending.count < Self.senderLimit || pending[element] != nil {
                            pending[element] = time
                            return
                        }
                    }
                    // New windows are outside the original sibling set and remain observable.
                    // Once focus or a sheet changes, or the target closes, an old sibling can be the result.
                    if name == kAXFocusedWindowChangedNotification || name == kAXSheetCreatedNotification
                        || (name == kAXUIElementDestroyedNotification && element == target)
                    {
                        windowChanged = true
                        pending.removeAll()
                    }
                }
                schedule.record(at: time, liveRegion: name == SettleWatch.liveRegionChanged)
            }
        }

        var hasPendingValues: Bool { lock.withLock { !pending.isEmpty } }

        func resolveValues(by deadline: Deadline) {
            let candidates = lock.withLock {
                let values = pending
                pending = [:]
                return values
            }
            let read = AppReader.Read(budget: min(Timing.settleScopeRead, deadline.remaining))
            var latest: ContinuousClock.Instant?
            for (element, at) in candidates {
                let window: AXUIElement? = read.attribute(element, kAXWindowAttribute)
                if window.map(siblings.contains) != true { latest = max(latest ?? at, at) }
            }
            if let latest { lock.withLock { schedule.record(at: latest, liveRegion: false) } }
        }

        // A notification that arrived during classification still extends the wait.
        var quietUntil: ContinuousClock.Instant? {
            lock.withLock {
                guard let last = pending.values.max() else { return schedule.quietUntil }
                let provisional = last + Timing.settleQuiet
                return max(provisional, schedule.quietUntil ?? provisional)
            }
        }
    }

    init?(destination: Destination, siblings: Set<Int> = [], deadline: Deadline) {
        let read = AppReader.Read(budget: min(Timing.accessibilityRead, deadline.remaining))
        guard read.hasTime else { return nil }
        let pid = destination.pid
        let application = AppReader.application(pid)
        lastChange = Self.changeTracker(for: destination.window?.number, siblings, application, deadline)
        var created: AXObserver?
        let status = AXObserverCreate(pid, Self.callback, &created)
        if status == .cannotComplete { return nil }
        guard status == .success, let created else {
            observer = nil
            return
        }
        observer = created
        let context = Unmanaged.passUnretained(lastChange).toOpaque()
        for name in Self.notifications {
            guard read.limit(application) else { return nil }
            if AXObserverAddNotification(created, application, name as CFString, context) == .cannotComplete {
                return nil
            }
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)
    }

    /// Resolve the already-listed siblings once off the main thread. Unresolved windows keep
    /// their notifications. The callback can then match an exact sender without messaging the app.
    private static func changeTracker(
        for targetNumber: Int?, _ numbers: Set<Int>, _ application: AXUIElement, _ deadline: Deadline
    ) -> LastChange {
        guard let targetNumber, !numbers.isEmpty else { return LastChange() }
        let read = AppReader.Read(budget: min(Timing.settleScopeRead, deadline.remaining))
        guard let windows: [AXUIElement] = read.attribute(application, kAXWindowsAttribute) else { return LastChange() }
        var target: AXUIElement?
        var siblings: Set<AXUIElement> = []
        for window in windows {
            guard read.hasTime else { break }
            guard let id = read.id(window) else { continue }
            if id == targetNumber { target = window }
            if numbers.contains(id) { siblings.insert(window) }
        }
        guard let target else { return LastChange() }
        return LastChange(target: target, siblings: siblings)
    }

    deinit { stop() }

    /// Returns once the app is quiet, at the cap, or at the deadline, whichever comes first.
    func wait(until deadline: Deadline) async {
        let start = ContinuousClock.now
        let limit = min(deadline, Deadline(fromNow: Timing.settleCap))
        let cap = start + limit.remaining
        // Credit quiet time during dispatch only when an observed change is still settling.
        // Without that evidence the quiet interval starts when delivery returns.
        let observed = await quietUntil(by: limit)
        let floor = start + ((observed ?? start) > start ? Timing.settleAfterDelivery : Timing.settleQuiet)
        while ContinuousClock.now < cap {
            let quiet = await quietUntil(by: limit) ?? floor
            let next = min(max(floor, quiet), cap)
            let now = ContinuousClock.now
            if now >= next { return }
            // A second live update can shorten the estimate while this task is asleep.
            do {
                try await ContinuousClock().sleep(until: min(next, now + Timing.settleQuiet))
            } catch {
                return
            }
        }
    }

    private func quietUntil(by deadline: Deadline) async -> ContinuousClock.Instant? {
        if lastChange.hasPendingValues { await AppReader.onQueue { self.lastChange.resolveValues(by: deadline) } }
        return lastChange.quietUntil
    }

    private func stop() {
        guard let observer else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    /// Everything that means the interface is still moving.
    private static let liveRegionChanged = "AXLiveRegionChanged"

    private static let notifications = [
        kAXValueChangedNotification, kAXUIElementDestroyedNotification, kAXCreatedNotification,
        kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification, kAXWindowCreatedNotification,
        kAXTitleChangedNotification, kAXSelectedChildrenChangedNotification, kAXSelectedTextChangedNotification,
        kAXLayoutChangedNotification, kAXMenuOpenedNotification, kAXMenuClosedNotification,
        kAXRowCountChangedNotification, kAXSelectedRowsChangedNotification, kAXResizedNotification,
        kAXMovedNotification, kAXSheetCreatedNotification,
        liveRegionChanged,
    ]

    private static let callback: AXObserverCallback = { _, element, notification, context in
        guard let context else { return }
        let change = Unmanaged<LastChange>.fromOpaque(context).takeUnretainedValue()
        change.record(notification as String, element: element)
    }
}
