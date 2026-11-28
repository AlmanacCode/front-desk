// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import CoreGraphics

/// The user's last click, scroll or key press anywhere on the Mac, from two witnesses, so an app is
/// never brought forward while they type.
///
/// - The activity tap sees each event and who posted it, so it tells the user's input from Computer
///   Use's own. macOS hides key presses from it under secure input, though.
/// - The window server's counters (`CGEventSource.secondsSinceLastEventType`, combined session
///   state) see the keyboard, pointer and trackpad under secure input too, but not who posted an
///   event. Events posted to one process do not move them (checked: a key press posted to a pid
///   leaves the key counter where it was), and every key press and background click Front Desk
///   sends goes that way. Its foreground clicks do move them; the tap saw those at the same
///   instant, so a counter reading that matches input the tap judged not the user's is not theirs.
///
/// Pure apart from `counters()`, so the decision is tested with chosen instants.
enum LastInputAnywhere {
    /// The input that can reach an app in front: key presses, clicks and scrolls. The tap listens
    /// for the same.
    static let mouseTypes: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
    static let types: [CGEventType] = [.keyDown] + mouseTypes
    static let keyTypes: [CGEventType] = [.keyDown, .flagsChanged]

    struct Counter: Equatable {
        let type: CGEventType
        /// Seconds since the window server last saw this type of event.
        let secondsAgo: Double

        func input(at now: ContinuousClock.Instant) -> UserInput? {
            // The counters say "never" with a huge or non-finite number.
            guard secondsAgo.isFinite, secondsAgo >= 0, secondsAgo < LastInputAnywhere.horizon else { return nil }
            return UserInput(
                at: now - .seconds(secondsAgo), typing: LastInputAnywhere.keyTypes.contains(type), appKnown: false)
        }
    }

    static func forApp(
        _ pid: Int32, frontmost: Int32?, received: UserInput?, unattributed: () -> UserInput?
    ) -> UserInput? {
        // With no reliable foreground owner, keep the conservative answer.
        guard frontmost == nil || frontmost == pid, let hidden = unattributed() else { return received }
        return received.map { $0.at >= hidden.at ? $0 : hidden } ?? hidden
    }

    /// The window server's counters now. Never asks for the private event-source state: on macOS
    /// 14 that call waits forever on a lock inside the window server's client library.
    static func counters() -> [Counter] {
        types.map { type in
            Counter(
                type: type, secondsAgo: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type))
        }
    }

    /// - Parameters:
    ///   - tap: the user's last input as the tap saw it.
    ///   - notUser: when the tap last saw input that was not the user's, by event type.
    static func latest(
        tap: UserInput?, counters: [Counter], notUser: [CGEventType.RawValue: ContinuousClock.Instant],
        now: ContinuousClock.Instant
    ) -> UserInput? {
        let counted = counters.compactMap { counter -> UserInput? in
            guard let input = counter.input(at: now) else { return nil }
            let at = input.at
            if let other = notUser[counter.type.rawValue], (at > other ? at - other : other - at) <= Timing.sameEvent {
                return nil
            }
            return input
        }
        return ([tap].compactMap { $0 } + counted).max { $0.at < $1.at }
    }

    /// The hardware clock keeps counting when macOS hides key events from the tap. It supplies
    /// a time only. It cannot say where the event went, so callers must yield conservatively.
    static func hardwareCounters(for types: [CGEventType]) -> [Counter] {
        types.map {
            Counter(type: $0, secondsAgo: CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0))
        }
    }

    static func latestHardware(_ counters: [Counter], now: ContinuousClock.Instant) -> UserInput? {
        counters.compactMap { $0.input(at: now) }.max { $0.at < $1.at }
    }

    /// Readings older than a day say nothing about now.
    private static let horizon: Double = 86_400
}
