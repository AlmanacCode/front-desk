// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core

/// Background browser status updates can be batched. Once a second update arrives, its
/// interval is better evidence of the current cadence than the initial timer allowance.
struct SettleSchedule: Sendable {
    private var ordinary: ContinuousClock.Instant?
    private var live: ContinuousClock.Instant?
    private var lastLive: ContinuousClock.Instant?

    var quietUntil: ContinuousClock.Instant? {
        guard let ordinary else { return live }
        return max(ordinary, live ?? ordinary)
    }

    static func earliestReply(
        after delivery: ContinuousClock.Instant, observedUntil: ContinuousClock.Instant?
    ) -> ContinuousClock.Instant {
        guard let observedUntil, observedUntil > delivery else { return delivery + Timing.settleQuiet }
        return delivery + Timing.settleAfterDelivery
    }

    mutating func record(at time: ContinuousClock.Instant, liveRegion: Bool) {
        guard liveRegion else {
            let until = time + Timing.settleQuiet
            ordinary = max(ordinary ?? until, until)
            return
        }
        let interval = lastLive.map { min(Timing.liveRegionQuiet, max(Timing.settleQuiet, (time - $0) * 2)) }
        live = time + (interval ?? Timing.liveRegionQuiet)
        lastLive = time
    }
}
