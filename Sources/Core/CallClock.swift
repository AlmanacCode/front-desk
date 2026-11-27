// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// The time a call reads and the waits it takes, given to it so tests run the waiting rules with a
/// clock they move by hand.
public struct CallClock: Sendable {
    public let now: @Sendable () -> ContinuousClock.Instant
    public let sleep: @Sendable (Duration) async throws -> Void

    public init(
        now: @escaping @Sendable () -> ContinuousClock.Instant,
        sleep: @escaping @Sendable (Duration) async throws -> Void
    ) {
        self.now = now
        self.sleep = sleep
    }

    public static let continuous = CallClock(now: { .now }, sleep: { try await Task.sleep(for: $0) })
}
