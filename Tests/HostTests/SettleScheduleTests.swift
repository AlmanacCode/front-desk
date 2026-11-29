// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Testing
import Wire

@testable import Host

struct SettleScheduleTests {
    @Test func anExpiredRequestDoesNotStartObservation() {
        #expect(SettleWatch(destination: .app(0), deadline: Deadline(millisecondsSince1970: 0)) == nil)
    }

    @Test func deliveryOnlyCreditsAQuietIntervalThatIsStillRunning() {
        let now = ContinuousClock.now
        for end in [nil, now - .milliseconds(1), now] {
            #expect(SettleSchedule.earliestReply(after: now, observedUntil: end) == now + Timing.settleQuiet)
        }
        #expect(
            SettleSchedule.earliestReply(after: now, observedUntil: now + .milliseconds(1))
                == now + Timing.settleAfterDelivery)
    }

    @Test func resolvingAnEarlierValueCannotShortenALaterQuietPeriod() {
        let now = ContinuousClock.now
        var schedule = SettleSchedule()
        schedule.record(at: now, liveRegion: false)
        schedule.record(at: now - .milliseconds(100), liveRegion: false)
        #expect(schedule.quietUntil == now + Timing.settleQuiet)
    }

    @Test func liveUpdatesUseTheObservedCadenceWithoutDiscardingOtherChanges() {
        let start = ContinuousClock.now
        var schedule = SettleSchedule()
        #expect(schedule.quietUntil == nil)
        schedule.record(at: start, liveRegion: true)
        #expect(schedule.quietUntil == start + Timing.liveRegionQuiet)
        schedule.record(at: start + .milliseconds(110), liveRegion: true)
        #expect(schedule.quietUntil == start + .milliseconds(110) + Timing.settleQuiet)
        schedule.record(at: start + .milliseconds(300), liveRegion: false)
        #expect(schedule.quietUntil == start + .milliseconds(300) + Timing.settleQuiet)
        schedule.record(at: start + .milliseconds(1110), liveRegion: true)
        schedule.record(at: start + .milliseconds(1150), liveRegion: false)
        #expect(schedule.quietUntil == start + .milliseconds(1110) + Timing.liveRegionQuiet)
    }
}
