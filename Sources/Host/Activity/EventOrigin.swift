// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Engine

/// Tells the user's input from input Front Desk posts itself, so an agent never waits for its own
/// clicks. Pure, so every case is tested without posting events.
enum EventOrigin {
    /// Values stamped in `kCGEventSourceUserData` on events Front Desk posts: the activity tap's
    /// self-test, and every event the engine posts, through any route.
    static let ownMarkers: Set<Int64> = [UserActivityTap.selfTestMarker, EngineLaunch.eventMarker]

    /// Other agents' computer-use processes, by executable name. Their input is an agent's, not the
    /// user's: an agent that yielded to it would wait for another agent while the user waits too.
    static let agentInputServices: Set<String> = ["SkyComputerUseService"]

    /// - Parameters:
    ///   - source: the posting process from `kCGEventSourceUnixProcessID`; 0 for the keyboard,
    ///     mouse and trackpad.
    ///   - target: the receiving process. App-generated events sent to itself are synthetic.
    ///   - parentOf: the parent of a process, so the host's own children (the engine) are known.
    ///   - nameOf: a process's executable name, to know another agent's input service.
    static func isUser(
        source: Int32, marker: Int64, hostPID: Int32, target: Int32 = 0, parentOf: (Int32) -> Int32?,
        nameOf: (Int32) -> String?
    ) -> Bool {
        if ownMarkers.contains(marker) { return false }
        if source == 0 { return true }
        guard source != target, source != hostPID, parentOf(source) != hostPID else { return false }
        return nameOf(source).map { !agentInputServices.contains($0) } ?? true
    }
}
