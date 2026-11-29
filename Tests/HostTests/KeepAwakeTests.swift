// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing

@testable import Host

/// An unattended Mac dimmed and locked mid-task, and every later call answered `screen_locked`:
/// nothing kept the display on while agents worked.
@MainActor
struct KeepAwakeTests {
    final class Counts {
        var begun: [String] = []
        var ended = 0
    }

    private func awake(_ counts: Counts) -> KeepAwake {
        KeepAwake(
            activity: KeepAwake.Activity(
                begin: { reason in
                    counts.begun.append(reason)
                    return NSObject()
                },
                end: { _ in counts.ended += 1 }))
    }

    @Test func theDisplayStaysOnFromTheFirstHeldAppUntilNoSessionHoldsOne() {
        let counts = Counts()
        let awake = awake(counts)
        awake.working(false)
        #expect(counts.begun.isEmpty && !awake.isHolding)
        awake.working(true)
        awake.working(true)
        #expect(counts.begun == [KeepAwake.reason])
        #expect(awake.isHolding)
        awake.working(false)
        awake.working(false)
        #expect(counts.ended == 1 && !awake.isHolding)
        awake.working(true)
        #expect(counts.begun.count == 2)
    }

    @Test func theAssertionIsNamedForFrontDesk() {
        #expect(KeepAwake.reason.hasPrefix("Front Desk"))
        #expect(!KeepAwake.reason.lowercased().contains("engine"))
    }
}
