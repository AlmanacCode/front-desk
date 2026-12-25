// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire

/// Keeps the display on while a session holds an app. On a Mac the person has left alone, the
/// display would dim and the Mac lock part way through a task, and every later call would answer
/// `screen_locked`; macOS could also nap the host, whose only window is its menu bar item. The hold
/// starts with the first held app and ends when no session holds one (idle release, `end`, Stop),
/// so the rest of the time the Mac sleeps as the user set it. It never wakes a display that is
/// already asleep, and macOS drops it if the host exits.
@MainActor
final class KeepAwake {
    /// Starts and ends macOS's activity; tests count the calls instead.
    struct Activity {
        var begin: @MainActor (_ reason: String) -> any NSObjectProtocol
        var end: @MainActor (any NSObjectProtocol) -> Void

        /// The display stays on and the host is not napped. The reason is the assertion's name in
        /// `pmset -g assertions` and Activity Monitor.
        static let system = Activity(
            begin: { reason in
                ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiated, .idleDisplaySleepDisabled], reason: reason)
            },
            end: { ProcessInfo.processInfo.endActivity($0) })
    }

    static let reason = "\(Product.name): an agent is working in an app"

    private let activity: Activity
    private var token: (any NSObjectProtocol)?

    init(activity: Activity = .system) {
        self.activity = activity
    }

    /// Whether the display is being kept on now.
    var isHolding: Bool { token != nil }

    /// Called whenever the sessions holding apps change.
    func working(_ working: Bool) {
        if working, token == nil {
            token = activity.begin(Self.reason)
            Log.activity.info("Keeping the display awake while agents work")
        } else if !working, let held = token {
            activity.end(held)
            token = nil
            Log.activity.info("The display sleeps as usual again")
        }
    }
}
