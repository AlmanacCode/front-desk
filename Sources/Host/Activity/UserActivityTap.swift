// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import ApplicationServices
import Carbon
import Core
import CoreGraphics
import Darwin
import Foundation
import Wire
import os

/// Notices the user clicking, scrolling and typing, and in which app, so an agent waits for them.
///
/// One listen-only tap at the annotated session tap point, where macOS has already named the app
/// each event goes to. It records that input happened and when, never which keys. It runs on a
/// thread of its own with its own run loop, because its callback must return in microseconds
/// whatever the main thread is doing.
///
/// macOS silently strips the key events from a tap created before the Accessibility switch is on,
/// so the tap is created only once it is, created again whenever the switch changes, and tested:
/// outside secure input it posts one marked key press (F20) to this process alone. While
/// macOS shields keys, the tap still attributes mouse input and the HID clock times key presses.
final class UserActivityTap: Sendable {
    /// Written by the tap's callback and read by the host. Holds no key codes and no app text.
    private struct Shared: Sendable {
        var port: TapPort?
        var selfTest: SelfTest = .notStarted
        var lastInput: [Int32: UserInput] = [:]
        var lastInputWithoutWindow: [Int32: UserInput] = [:]
        var lastInputInWindow: [Int32: [Int: UserInput]] = [:]
        /// The user's last input in any app.
        var lastAnywhere: UserInput?
        /// Kept after key events become visible again, so an older observation still goes stale.
        var lastUnattributed: UserInput?
        /// When the tap last saw input that was not the user's, by event type: Front Desk's own
        /// and other agents'. It tells such input apart in the window server's counters.
        var lastNotUser: [CGEventType.RawValue: ContinuousClock.Instant] = [:]
        /// Executable names of processes that posted events, so each is looked up once.
        var names: [Int32: String] = [:]
    }

    private enum SelfTest: Sendable, Equatable {
        case notStarted
        case starting
        case deferred
        case waiting(since: ContinuousClock.Instant)
        case passed
        case failed
    }

    /// Window number of the receiving NSEvent at the annotated session tap.
    private static let receivingWindow = CGEventField(rawValue: 51)

    /// Stamped in `kCGEventSourceUserData` on the test press, so the callback knows its own.
    static let selfTestMarker: Int64 = 0x4355_5345_4C46_5445

    private let shared = OSAllocatedUnfairLock(initialState: Shared())
    private let hostPID = getpid()
    /// Runs on the tap's thread for each input of the user's, with whether it was a key press and
    /// the process it goes to; it must return at once.
    private let onUserInput: @Sendable (_ typing: Bool, _ target: Int32) -> Void

    init(onUserInput: @escaping @Sendable (_ typing: Bool, _ target: Int32) -> Void = { _, _ in }) {
        self.onUserInput = onUserInput
    }

    /// Mouse input and visible keys belong to their receiving app. Hidden hardware activity
    /// belongs to the foreground, so typing in the person's app cannot block work behind it.
    func lastInput(inApp pid: Int32) -> UserInput? {
        LastInputAnywhere.forApp(
            pid, frontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            received: shared.withLock { $0.lastInput[pid] },
            unattributed: { lastUnattributed(secureInput: IsSecureEventInputEnabled()) })
    }

    func lastInput(inWindow window: Window) -> UserInput? {
        let received = shared.withLock { state in
            let exact = state.lastInputInWindow[window.pid]?[window.number]
            let unknown = state.lastInputWithoutWindow[window.pid]
            return [exact, unknown].compactMap { $0 }.max { $0.at < $1.at }
        }
        return LastInputAnywhere.forApp(
            window.pid, frontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier, received: received,
            unattributed: { lastUnattributed(secureInput: IsSecureEventInputEnabled()) })
    }

    /// The user's last input in any app, by both witnesses.
    func lastInputAnywhere() -> UserInput? {
        let hidden = lastUnattributed(secureInput: IsSecureEventInputEnabled())
        let (tap, notUser) = shared.withLock { ($0.lastAnywhere, $0.lastNotUser) }
        let latest = LastInputAnywhere.latest(
            tap: tap, counters: LastInputAnywhere.counters(), notUser: notUser, now: .now)
        return [latest, hidden].compactMap { $0 }.max { $0.at < $1.at }
    }

    private func lastUnattributed(secureInput: Bool) -> UserInput? {
        let (port, test) = shared.withLock { ($0.port, $0.selfTest) }
        let mouseWatched = port.map { CGEvent.tapIsEnabled(tap: $0.port) } == true
        var types = secureInput || test != .passed ? LastInputAnywhere.keyTypes : []
        if !mouseWatched { types += LastInputAnywhere.mouseTypes }
        let counters = LastInputAnywhere.hardwareCounters(for: types)
        let hidden = LastInputAnywhere.latestHardware(counters, now: .now)
        return shared.withLock {
            if let hidden, $0.lastUnattributed.map({ $0.at < hidden.at }) ?? true {
                $0.lastUnattributed = hidden
            }
            return $0.lastUnattributed
        }
    }

    /// What `computer doctor` reports. `trusted` is the Accessibility switch, read by the caller.
    func state(trusted: Bool, secureInput: Bool) -> UserActivityState {
        guard trusted else { return .needsSwitch }
        return shared.withLock { shared in
            let listening = shared.port.map { CGEvent.tapIsEnabled(tap: $0.port) } == true
            if secureInput && listening { return .ready }
            return switch shared.selfTest {
            case .passed: listening ? .ready : .checking
            case .notStarted, .starting, .deferred, .waiting: .checking
            case .failed: .noKeyPresses
            }
        }
    }

    /// Follows the Accessibility switch and remembers hidden activity even between calls.
    func refresh(trusted: Bool, at now: ContinuousClock.Instant) {
        let secure = IsSecureEventInputEnabled()
        if trusted { _ = lastUnattributed(secureInput: secure) }
        switch nextStep(trusted: trusted, secureInput: secure, at: now) {
        case .none: break
        case .start: start()
        case .end: end()
        case .restart:
            // A tap installed while keys were shielded may have had its mask reduced.
            end()
            refresh(trusted: trusted, at: now)
        }
    }

    private enum Step {
        case none
        case start
        case end
        case restart
    }

    private func nextStep(trusted: Bool, secureInput: Bool, at now: ContinuousClock.Instant) -> Step {
        shared.withLock { shared in
            guard trusted else {
                if shared.port != nil { return .end }
                shared.selfTest = .notStarted
                return .none
            }
            if shared.port == nil && shared.selfTest == .notStarted {
                shared.selfTest = .starting
                return .start
            }
            if case .waiting(let since) = shared.selfTest {
                if secureInput {
                    shared.selfTest = .deferred
                } else if now - since > Timing.activitySelfTest {
                    shared.selfTest = .failed
                    Log.activity.error("The activity tap received no key press from its self-test")
                }
            }
            return shared.selfTest == .deferred && !secureInput ? .restart : .none
        }
    }

    /// Ends the tap; the next refresh creates a new one if the switch is on. Called when macOS says
    /// an Accessibility switch changed: a tap that outlived the switch going off and on can stay
    /// blind, so it is replaced rather than trusted.
    func end() {
        let port = shared.withLock { shared in
            defer {
                shared.port = nil
                shared.selfTest = .notStarted
            }
            return shared.port
        }
        // Invalidating the port removes its source, so the tap thread's run loop finishes.
        if let port { CFMachPortInvalidate(port.port) }
    }

    private func start() {
        let thread = Thread { [self] in run() }
        thread.name = "user activity tap"
        thread.start()
    }

    private func run() {
        let mask = LastInputAnywhere.types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard
            let port = CGEvent.tapCreate(
                tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                eventsOfInterest: mask, callback: tapCallback, userInfo: Unmanaged.passUnretained(self).toOpaque())
        else {
            Log.activity.error("macOS refused to create the activity tap")
            shared.withLock { $0.selfTest = .failed }
            return
        }
        let handle = TapPort(port: port)
        let installed = shared.withLock { shared in
            guard shared.port == nil, shared.selfTest == .starting else { return false }
            shared.port = handle
            return true
        }
        // Two refreshes raced to start a tap; the first one won.
        guard installed else { return CFMachPortInvalidate(port) }
        let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        Log.activity.info("Started the activity tap")
        testIfPossible()
        CFRunLoopRun()
        Log.activity.info("Ended the activity tap")
    }

    /// Posts the marked test press to this process only, after macOS has stopped shielding keys.
    private func testIfPossible() {
        if IsSecureEventInputEnabled() {
            shared.withLock { $0.selfTest = .deferred }
            return
        }
        guard Self.keyPressesReach(tapsOf: hostPID),
            let press = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_F20), keyDown: true)
        else {
            Log.activity.error("The activity tap cannot test key delivery")
            shared.withLock { $0.selfTest = .failed }
            return
        }
        shared.withLock { $0.selfTest = .waiting(since: .now) }
        press.setIntegerValueField(.eventSourceUserData, value: Self.selfTestMarker)
        press.postToPid(hostPID)
    }

    /// Runs on the tap's thread for every event.
    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            Log.activity.error(
                "macOS disabled the activity tap (\(type.rawValue, privacy: .public)); enabling it again")
            shared.withLock { shared in
                if let port = shared.port { CGEvent.tapEnable(tap: port.port, enable: true) }
            }
            return
        default:
            break
        }
        let source = Int32(truncatingIfNeeded: event.getIntegerValueField(.eventSourceUnixProcessID))
        let marker = event.getIntegerValueField(.eventSourceUserData)
        if marker == Self.selfTestMarker && source == hostPID {
            shared.withLock { $0.selfTest = .passed }
            return
        }
        let now = ContinuousClock.Instant.now
        let reported = Int32(truncatingIfNeeded: event.getIntegerValueField(.eventTargetUnixProcessID))
        let (target, window) = Self.target(of: event, type: type, reported: reported)
        guard
            EventOrigin.isUser(
                source: source, marker: marker, hostPID: hostPID, target: target,
                parentOf: Self.parent, nameOf: name(of:))
        else {
            shared.withLock { $0.lastNotUser[type.rawValue] = now }
            return
        }
        let input = UserInput(at: now, typing: type == .keyDown, window: window)
        shared.withLock { shared in
            shared.lastInput[target] = input
            if let window {
                shared.lastInputInWindow[target, default: [:]][window] = input
            } else {
                shared.lastInputWithoutWindow[target] = input
            }
            shared.lastAnywhere = input
        }
        onUserInput(input.typing, target)
    }

    private static func target(of event: CGEvent, type: CGEventType, reported: Int32) -> (Int32, Int?) {
        guard let field = receivingWindow,
            let window = UInt32(exactly: event.getIntegerValueField(field)), window != 0,
            let owner = WindowList.owner(of: window), type != .keyDown || owner == reported
        else { return (reported, nil) }
        return (owner, Int(window))
    }

    /// Whether macOS kept key presses in the mask of a tap owned by `pid`: it strips them, without
    /// failing, from a tap it does not trust.
    private static func keyPressesReach(tapsOf pid: pid_t) -> Bool {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success, count > 0 else { return false }
        var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count))
        guard CGGetEventTapList(count, &taps, &count) == .success else { return false }
        let keyDown = CGEventMask(1) << CGEventType.keyDown.rawValue
        return taps.prefix(Int(count)).contains { $0.tappingProcess == pid && $0.eventsOfInterest & keyDown != 0 }
    }

    /// A posting process's executable name, read once per pid. Processes that post events are few.
    private func name(of pid: Int32) -> String? {
        if let known = shared.withLock({ $0.names[pid] }) { return known }
        // MAXCOMLEN is 16; proc_name fills at most twice that.
        var buffer = [CChar](repeating: 0, count: 64)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        let name = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self)
        shared.withLock { $0.names[pid] = name }
        return name
    }

    private static func parent(of pid: Int32) -> Int32? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Int32(bitPattern: info.pbi_ppid)
    }
}

/// The tap's mach port, shared between the tap's thread (which runs it) and the host (which ends
/// it). `@unchecked` because CF types are not marked Sendable; enabling and invalidating a mach
/// port are safe from any thread.
private final class TapPort: @unchecked Sendable {
    let port: CFMachPort

    init(port: CFMachPort) {
        self.port = port
    }
}

/// A C function, so it captures nothing; `userInfo` is the tap, which lives as long as the host.
private let tapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    if let userInfo {
        Unmanaged<UserActivityTap>.fromOpaque(userInfo).takeUnretainedValue().handle(type, event)
    }
    return Unmanaged.passUnretained(event)
}
