// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// Whether the person is at the Mac, as far as an ask needs to know: an agent waiting for someone
/// who is asleep or away should hear so and move on, while the ask stays open for their return.
public enum Presence: Sendable, Equatable {
    case here
    /// No click, scroll or key press from the person's own hardware for this long.
    case away(idle: Duration)
    /// The screen is locked, asleep, or another user is on it.
    case locked

    public static func of(screen: ScreenState, idle: Duration?) -> Presence {
        guard screen == .unlocked else { return .locked }
        guard let idle, idle >= Timing.personAway else { return .here }
        return .away(idle: idle)
    }

    /// One sentence for a `waiting_for_person` detail, or nil while the person is here.
    func sentence(ask id: String) -> String? {
        let why: String
        switch self {
        case .here: return nil
        case .locked: why = "The Mac's screen is locked, so the person is away."
        case .away(let idle):
            let minutes = Int(idle.components.seconds / 60)
            why =
                "The person has not used the Mac for \(minutes) minute\(minutes == 1 ? "" : "s"), so they may be away."
        }
        return why + " The ask stays open on their tile for when they return. Don't wait on it now: do the rest of "
            + "your task, or tell your user what you need and end your turn. To look once more, run "
            + "`computer wait \(id) --for 30s`."
    }

    var context: [String: JSONValue] {
        switch self {
        case .here: [:]
        case .locked: ["person": .string("locked")]
        case .away(let idle): ["person": .string("away"), "idle_s": .number(Double(idle.components.seconds))]
        }
    }
}
