// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import ApplicationServices
import Core
import Foundation
import Wire
import os

/// Waits for an app's interface to settle after an action: until it has sent no Accessibility
/// change notification for `Timing.settleQuiet`, at most `Timing.settleCap`. Observing starts
/// before the action, so changes during it count too. Without Accessibility access there are no
/// notifications; the wait is then the quiet period alone.
final class SettleWatch: @unchecked Sendable {
    private let observer: AXObserver?
    private let lastChange = LastChange()

    /// When the app last reported a change. Written by the observer callback on the main run loop,
    /// read by the waiting task.
    private final class LastChange: Sendable {
        let instant = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)
    }

    init?(pid: Int32) {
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
        let read = AppReader.Read()
        for name in Self.notifications where read.limit(application) {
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
        while true {
            // Count quiet time already observed during delivery. With no signal, wait a full period.
            let last = lastChange.instant.withLock { $0 } ?? start
            let next = min(last + Timing.settleQuiet, cap)
            if ContinuousClock.now >= next { return }
            do {
                try await ContinuousClock().sleep(until: next)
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
    private static let notifications = [
        kAXValueChangedNotification, kAXUIElementDestroyedNotification, kAXCreatedNotification,
        kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification, kAXWindowCreatedNotification,
        kAXTitleChangedNotification, kAXSelectedChildrenChangedNotification, kAXSelectedTextChangedNotification,
        kAXLayoutChangedNotification, kAXMenuOpenedNotification, kAXMenuClosedNotification,
        kAXRowCountChangedNotification, kAXSelectedRowsChangedNotification, kAXResizedNotification,
        kAXMovedNotification, kAXSheetCreatedNotification,
    ]

    private static let callback: AXObserverCallback = { _, _, _, context in
        guard let context else { return }
        Unmanaged<LastChange>.fromOpaque(context).takeUnretainedValue().instant.withLock { $0 = .now }
    }
}
