// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// The difference between elapsed time and awake time detects sleep without trusting the wall
/// clock, which can also jump on a manual or network time adjustment.
public struct SleepTiming: Sendable {
    private let elapsed = ContinuousClock.now
    private let awake = SuspendingClock.now

    public init() {}

    public var slept: Bool {
        Self.slept(elapsed: ContinuousClock.now - elapsed, awake: SuspendingClock.now - awake)
    }

    static func slept(elapsed: Duration, awake: Duration) -> Bool {
        // Allow for the small gap between taking the two samples.
        elapsed - awake >= .milliseconds(250)
    }
}
