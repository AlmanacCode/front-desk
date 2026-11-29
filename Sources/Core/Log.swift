// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
public import os

/// The host's loggers, one per area. App text is always logged `.private`; app names, bundle
/// IDs, Problem types and timings are `.public`.
public enum Log {
    public static let socket = Logger(subsystem: subsystem, category: "socket")
    public static let sessions = Logger(subsystem: subsystem, category: "sessions")
    public static let activity = Logger(subsystem: subsystem, category: "activity")
    public static let engine = Logger(subsystem: subsystem, category: "engine")
    public static let script = Logger(subsystem: subsystem, category: "script")
    public static let setup = Logger(subsystem: subsystem, category: "setup")
    public static let ui = Logger(subsystem: subsystem, category: "ui")
    /// The agent desk (development builds, opt-in): its displays, caught windows and browser.
    public static let desk = Logger(subsystem: subsystem, category: "desk")
    /// Set FrontDeskTiming in the host's launch arguments to collect counts and durations.
    public static let timingEnabled = UserDefaults.standard.bool(forKey: "FrontDeskTiming")
    public static let timing = Logger(subsystem: subsystem, category: "timing")

    /// The running bundle's ID, so the development and release builds log apart. Test runners and
    /// a bare `swift build` binary have none; they log under the product's name.
    private static let subsystem = Bundle.main.bundleIdentifier ?? "computer-use"
}
