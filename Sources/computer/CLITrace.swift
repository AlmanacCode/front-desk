// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin

/// Timing records go to stderr only when requested. The clock is shared with the benchmark parent,
// so it can measure startup even though nothing in Swift runs until dyld and the runtime are ready.
enum CLITrace {
    static let enabled = getenv("FRONT_DESK_TIMING").map { String(cString: $0) == "1" } ?? false

    static func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

    static func microseconds(since start: UInt64, until end: UInt64) -> UInt64 { (end - start) / 1_000 }

    static func emit(_ line: String) {
        fputs("timing cli " + line + "\n", stderr)
    }
}
