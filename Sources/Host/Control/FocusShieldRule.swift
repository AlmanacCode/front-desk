// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation

/// Pure event-routing decisions for `FocusShield`, separated from `CGEventTap` so every rule is
/// verified directly by unit tests without posting window-server events.
enum FocusShieldRule {
    /// Window-server process notification subtypes delivered on event type 21 (`field 64`).
    enum ProcessNotification {
        static let keyFocusTaken: Int64 = 0x4000
        static let keyFocusChanged: Int64 = 0xf102
    }

    /// AppKit-defined window activation subtypes delivered on event type 13 (`field 99`).
    enum AppKitSubtype {
        static let applicationDeactivated: Int64 = 2
        static let windowResignedKey: Int64 = 22
        static let windowResignedMain: Int64 = 23

        static let backgroundDropSet: Set<Int64> = [
            applicationDeactivated, windowResignedKey, windowResignedMain,
        ]
    }

    /// Action for a system-level process-notification event (type 21).
    enum NotificationAction: Equatable {
        case pass
        case drop
        case releaseFocusTheft(id: Int32)
    }

    /// Action for a physical user key event arriving at the session tap.
    enum KeyAction: Equatable {
        case pass
        case rerouteToFront(pid: Int32)
    }

    /// Decides how to handle a window-server process notification while agents hold background apps.
    ///
    /// - Drops `keyFocusTaken` sent to the user's frontmost app so it keeps its active editing state.
    /// - Releases focus theft (`SLPSReleaseKeyFocusWithID`) when a watched background app or a remote
    ///   panel it owns reports `keyFocusChanged` with a positive theft token.
    static func processNotification(
        subtype: Int64,
        targetPID: Int32,
        focusTheftID: Int32,
        frontPID: Int32?,
        watched: Set<Int32>,
        responsibleOf: (Int32) -> Int32?
    ) -> NotificationAction {
        guard !watched.isEmpty, let frontPID else { return .pass }
        if subtype == ProcessNotification.keyFocusTaken, targetPID == frontPID {
            return .drop
        }
        if subtype == ProcessNotification.keyFocusChanged, focusTheftID > 0 {
            let stolenByWatched =
                targetPID != frontPID
                && (watched.contains(targetPID) || responsibleOf(targetPID).map(watched.contains) == true)
            if stolenByWatched {
                return .releaseFocusTheft(id: focusTheftID)
            }
        }
        return .pass
    }

    /// Decides whether a per-PID AppKit-defined event (type 13) should be dropped to keep a
    /// background agent-controlled app convinced its window remains active and key.
    static func shouldDropAppKitEvent(
        subtype: Int64,
        pid: Int32,
        frontPID: Int32?,
        watched: Set<Int32>
    ) -> Bool {
        guard watched.contains(pid), pid != frontPID else { return false }
        return AppKitSubtype.backgroundDropSet.contains(subtype)
    }

    /// Decides whether a per-PID mouse event should be dropped so outside user clicks do not
    /// dismiss an open menu inside a background app being driven by an agent.
    static func shouldDropOutsideMouseEvent(
        pid: Int32,
        windowOwnerPID: Int32?,
        frontPID: Int32?,
        watched: Set<Int32>,
        isOwnSyntheticEvent: Bool
    ) -> Bool {
        guard !isOwnSyntheticEvent, watched.contains(pid), pid != frontPID else { return false }
        guard let windowOwnerPID, windowOwnerPID > 0 else { return false }
        return windowOwnerPID != pid
    }

    /// Decides whether a physical user keystroke is about to land in a watched background app (or
    /// one of its remote panels) and should be rerouted straight to the user's frontmost app.
    static func keyEvent(
        isUserKey: Bool,
        targetPID: Int32,
        frontPID: Int32?,
        watched: Set<Int32>,
        responsibleOf: (Int32) -> Int32?
    ) -> KeyAction {
        guard isUserKey, !watched.isEmpty, let frontPID, targetPID > 0, targetPID != frontPID else {
            return .pass
        }
        let intoWatched =
            watched.contains(targetPID) || responsibleOf(targetPID).map(watched.contains) == true
        return intoWatched ? .rerouteToFront(pid: frontPID) : .pass
    }
}
