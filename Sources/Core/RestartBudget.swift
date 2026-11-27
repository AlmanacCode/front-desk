// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// Decides when a failed child process may be started again: after a growing delay, and not at
/// all once too many failures fall inside the window. Pure, so the policy is tested without
/// processes or clocks.
public struct RestartBudget: Sendable {
    private let delays: [Duration]
    private let limit: Int
    private let window: Duration
    private var failures: [ContinuousClock.Instant] = []

    public init(
        delays: [Duration] = Timing.engineRestartDelays,
        limit: Int = Limits.engineFailuresPerWindow,
        window: Duration = Timing.engineRestartWindow
    ) {
        precondition(!delays.isEmpty && limit > 0, "a restart budget needs a delay and a limit")
        self.delays = delays
        self.limit = limit
        self.window = window
    }

    public enum Decision: Sendable, Equatable {
        case startNow
        case startAfter(Duration)
        case exhausted
    }

    public mutating func recordFailure(at instant: ContinuousClock.Instant) {
        failures.append(instant)
    }

    public func decision(at instant: ContinuousClock.Instant) -> Decision {
        let recent = failures.filter { instant - $0 < window }
        guard let last = recent.last else { return .startNow }
        guard recent.count < limit else { return .exhausted }
        let delay = delays[min(recent.count, delays.count) - 1]
        let waited = instant - last
        return waited >= delay ? .startNow : .startAfter(delay - waited)
    }
}
