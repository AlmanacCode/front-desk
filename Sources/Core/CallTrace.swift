// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// Where one call's time went, part by part, for the `timing` log. Speed is a feature: an agent
/// waits for every action, and a person watches it. To read the trace:
/// `log stream --level info --predicate 'category == "timing"'`.
struct CallTrace: Sendable {
    private var spans: [(name: String, duration: Duration)] = []

    /// Adds the time since `start` to the part called `name`; a part that runs twice adds up.
    mutating func add(_ name: String, since start: ContinuousClock.Instant, now: ContinuousClock.Instant) {
        guard Log.timingEnabled else { return }
        let duration = now - start
        if let index = spans.firstIndex(where: { $0.name == name }) {
            spans[index].duration += duration
        } else {
            spans.append((name, duration))
        }
    }

    /// `checks 3 · input 712 · settle 260 · read 41`, in milliseconds, in the order the parts first ran.
    var text: String {
        spans.map { "\($0.name) \(Self.milliseconds($0.duration))" }.joined(separator: " · ")
    }

    static func milliseconds(_ duration: Duration) -> Int {
        Int((duration.timeInterval * 1000).rounded())
    }
}
