// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// Every duration the Chrome extension's side of the host waits for.
enum BrowserTiming {
    /// How long a relay's request waits for an order before the host answers that there is none
    /// and the relay asks again: long enough to cost nothing, short enough that a relay whose
    /// Chrome closed is noticed. The CLI waits a little longer for the answer (`Timing.browserRequest`).
    static let relayWait: Duration = .seconds(20)
    /// How long an order waits for the extension's answer. Chrome makes a window in about 50 ms; an
    /// order that has had no answer by then is not going to get one.
    static let answer: Duration = .seconds(5)
    /// How long the host looks for the window Chrome made among Chrome's Accessibility windows.
    static let windowAppears: Duration = .seconds(2)
    static let windowPoll: Duration = .milliseconds(50)
}
