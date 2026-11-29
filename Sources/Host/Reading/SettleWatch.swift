// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import ApplicationServices
import Core
import Foundation
import Wire
import os

/// Waits for an app's interface to settle, bounded by `Timing.settleCap`. Observing starts
/// before the action, so changes during it count too. Without Accessibility access there are no
/// notifications; the wait is then the quiet period alone.
final class SettleWatch: @unchecked Sendable {
    private let observer: AXObserver?
    private let lastChange = LastChange()

    /// The callback runs on the main run loop and the waiter runs on a different executor.
    private final class LastChange: Sendable {
        let schedule = OSAllocatedUnfairLock(initialState: SettleSchedule())
    }

    init?(pid: Int32, deadline: Deadline) {
        let read = AppReader.Read(budget: min(Timing.accessibilityRead, deadline.remaining))
        guard read.hasTime else { return nil }
        let application = AppReader.application(pid)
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

    deinit { stop() }

    /// Returns once the app is quiet, at the cap, or at the deadline, whichever comes first.
    func wait(until deadline: Deadline) async {
        let start = ContinuousClock.now
        let cap = min(start + Timing.settleCap, start + deadline.remaining)
        // Credit quiet time during dispatch only when an observed change is still settling.
        // Without that evidence the quiet interval starts when delivery returns.
        let observed = lastChange.schedule.withLock { $0.quietUntil }
        let floor = start + ((observed ?? start) > start ? Timing.settleAfterDelivery : Timing.settleQuiet)
        while true {
            let quiet = lastChange.schedule.withLock { $0.quietUntil } ?? floor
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

    private static let callback: AXObserverCallback = { _, _, notification, context in
        guard let context else { return }
        let live = notification as String == liveRegionChanged
        Unmanaged<LastChange>.fromOpaque(context).takeUnretainedValue().schedule.withLock {
            $0.record(at: .now, liveRegion: live)
        }
    }
}
