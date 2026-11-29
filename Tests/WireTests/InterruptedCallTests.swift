// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing

@testable import Wire

struct InterruptedCallTests {
    @Test func sleepPreservesAnUnknownEffectAndWordingDirectsTheNextStep() {
        #expect(!SleepTiming.slept(elapsed: .seconds(10), awake: .seconds(10)))
        #expect(SleepTiming.slept(elapsed: .seconds(10), awake: .seconds(2)))
        #expect(Problem.interruptedBySleep().effect == .none)
        #expect(Problem.interruptedBySleep(effect: .unknown).type == .outcomeUnknown)
        #expect(Problem.interruptedBySleep(effect: .unknown).detail.contains("Check `computer state`"))
    }

    @Test func onlyDiskSpaceErrorsTellTheUserToFreeSpace() {
        #expect(DiskSpace.exhausted(CocoaError(.fileWriteOutOfSpace)))
        #expect(DiskSpace.exhausted(POSIXError(.ENOSPC)))
        #expect(!DiskSpace.exhausted(CocoaError(.fileWriteNoPermission)))
    }
}
