// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import ApplicationServices
import Core
import Foundation
import Wire
import os

/// Moves each window an agent opens onto the agent desk the moment Accessibility reports it, so it
/// never stays on the person's screen long enough to take their Stage Manager stage.
///
/// Whose a new window is follows the rule Agent Screen (MIT) published for the same problem: the
/// agent's when the agent's input reached its app in the last few seconds and the person has not
/// used the app since, every window of an app the desk owns (its browser), and every window of an
/// app an agent opened in the last half minute, unless the person used it. Anything else stays
/// where it opened.
///
/// The observers live on a thread of their own with its own run loop: a move waits for the app
/// to answer, and neither the main thread nor Swift's pool may wait on an app.
final class WindowCatch: NSObject, @unchecked Sendable {
    /// What the catch knows of one app, shared between the observers' thread and the desk.
    struct Rule: Sendable {
        var target: DeskFrame
        var agentActed: ContinuousClock.Instant?
        var opened: ContinuousClock.Instant?
        /// Every window is the agent's: an app the desk itself runs for agents.
        var everyWindow = false
        /// Windows placed on the desk so far, to step each one down from the last.
        var placed = 0
    }

    /// A window the catch moved, or found too late to move.
    struct Caught: Sendable {
        let pid: Int32
        let window: Int
        /// From the notice to the move's answer.
        let milliseconds: Int
        let moved: Bool
    }

    private let rules = OSAllocatedUnfairLock(initialState: [Int32: Rule]())
    /// Touched only on `thread`.
    private var observers: [Int32: AXObserver] = [:]
    private let personInput: @Sendable (Int32) -> UserInput?
    private let onCatch: @Sendable (Caught) -> Void
    private var thread: Thread?

    init(personInput: @escaping @Sendable (Int32) -> UserInput?, onCatch: @escaping @Sendable (Caught) -> Void) {
        self.personInput = personInput
        self.onCatch = onCatch
        super.init()
        let thread = Thread {
            RunLoop.current.add(Port(), forMode: .default)
            while true { RunLoop.current.run(mode: .default, before: .distantFuture) }
        }
        thread.name = "agent desk windows"
        thread.qualityOfService = .userInteractive
        thread.start()
        self.thread = thread
    }

    /// Starts catching the app's new windows for `target`, and returns once the observer is in
    /// place, so an input sent after this cannot open a window the catch misses.
    func watch(_ pid: Int32, target: DeskFrame, everyWindow: Bool = false) async {
        remember(pid, target: target, everyWindow: everyWindow)
        await AppReader.onQueue { [self] in
            guard let thread else { return }
            perform(#selector(observe(_:)), on: thread, with: NSNumber(value: pid), waitUntilDone: true)
        }
    }

    /// The rule for the app, without its observer.
    func remember(_ pid: Int32, target: DeskFrame, everyWindow: Bool = false) {
        rules.withLock { rules in
            var rule = rules[pid] ?? Rule(target: target)
            rule.target = target
            rule.everyWindow = rule.everyWindow || everyWindow
            rules[pid] = rule
        }
    }

    /// The desk display the app's next windows go to.
    func retarget(_ pid: Int32, to target: DeskFrame) {
        rules.withLock { $0[pid]?.target = target }
    }

    /// An agent's input is about to reach, or just reached, the app.
    func agentActs(on pid: Int32, at now: ContinuousClock.Instant = .now) {
        rules.withLock { $0[pid]?.agentActed = now }
    }

    /// An agent just opened the app: its first windows are the agent's.
    func opened(_ pid: Int32, at now: ContinuousClock.Instant = .now) {
        rules.withLock { $0[pid]?.opened = now }
    }

    func forget(_ pid: Int32) {
        rules.withLock { $0[pid] = nil }
        guard let thread else { return }
        perform(#selector(unobserve(_:)), on: thread, with: NSNumber(value: pid), waitUntilDone: false)
    }

    /// Whose a window the app just made is: the agent's, by the rule above.
    func isAgents(_ pid: Int32, at now: ContinuousClock.Instant) -> Bool {
        guard let rule = rules.withLock({ $0[pid] }) else { return false }
        if rule.everyWindow { return true }
        let byInput = rule.agentActed.map { now - $0 <= DeskTiming.agentWindow } ?? false
        let byOpening = rule.opened.map { now - $0 <= DeskTiming.coldStart } ?? false
        guard byInput || byOpening, let since = [rule.agentActed, rule.opened].compactMap({ $0 }).max() else {
            return false
        }
        // The person used the app after the agent did: the window may be theirs.
        if let person = personInput(pid), person.at > since { return false }
        return true
    }

    /// The point a new window of the app goes to on its desk display: below the desk's menu bar,
    /// each one stepped down from the last so none hides another's title.
    func placement(for pid: Int32) -> (origin: CGPoint, desk: DeskFrame)? {
        rules.withLock { rules in
            guard var rule = rules[pid] else { return nil }
            let step = Double(rule.placed % Self.steps) * Self.stepSize
            rule.placed += 1
            rules[pid] = rule
            let frame = rule.target
            return (CGPoint(x: frame.x + Self.inset + step, y: frame.y + Self.menuBarClearance + step), frame)
        }
    }

    // On the observers' thread.

    @objc private func observe(_ number: NSNumber) {
        let pid = number.int32Value
        guard observers[pid] == nil else { return }
        var created: AXObserver?
        guard AXObserverCreate(pid, Self.callback, &created) == .success, let created else {
            Log.desk.error("The agent desk can't watch an app's windows")
            return
        }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, Float(DeskTiming.move.timeInterval))
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard
            AXObserverAddNotification(created, application, kAXWindowCreatedNotification as CFString, context)
                == .success
        else {
            Log.desk.error("An app refused the agent desk's window watch")
            return
        }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(created), .defaultMode)
        observers[pid] = created
    }

    @objc private func unobserve(_ number: NSNumber) {
        guard let observer = observers.removeValue(forKey: number.int32Value) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    private static let callback: AXObserverCallback = { _, element, _, context in
        guard let context else { return }
        Unmanaged<WindowCatch>.fromOpaque(context).takeUnretainedValue().created(element)
    }

    private func created(_ element: AXUIElement) {
        let noticed = ContinuousClock.now
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success else { return }
        AXUIElementSetMessagingTimeout(element, Float(DeskTiming.move.timeInterval))
        guard AppReader.attribute(element, kAXRoleAttribute) as String? == kAXWindowRole,
            let subrole: String = AppReader.attribute(element, kAXSubroleAttribute), Self.subroles.contains(subrole),
            isAgents(pid, at: noticed), let place = placement(for: pid)
        else { return }
        var window: CGWindowID = 0
        if let number = AppReader.windowNumber { _ = number(element, &window) }
        // Born on the desk already (the agents' browser opens its windows there): leave it be.
        if let position: AXValue = AppReader.attribute(element, kAXPositionAttribute) {
            var point = CGPoint.zero
            if AXValueGetValue(position, .cgPoint, &point), Self.contains(place.desk, point) {
                onCatch(Caught(pid: pid, window: Int(window), milliseconds: 0, moved: false))
                return
            }
        }
        let moved = Self.move(element, to: place.origin, within: place.desk)
        onCatch(
            Caught(
                pid: pid, window: Int(window), milliseconds: DeskTiming.milliseconds(.now - noticed), moved: moved))
    }

    /// Moves a window by Accessibility, shrinking it first if it would not fit on the desk display.
    static func move(_ window: AXUIElement, to origin: CGPoint, within desk: DeskFrame) -> Bool {
        var point = origin
        if let value: AXValue = AppReader.attribute(window, kAXSizeAttribute) {
            var size = CGSize.zero
            if AXValueGetValue(value, .cgSize, &size) {
                let room = CGSize(
                    width: desk.x + desk.width - origin.x - inset, height: desk.y + desk.height - origin.y - inset)
                if size.width > room.width || size.height > room.height {
                    var fitted = CGSize(width: min(size.width, room.width), height: min(size.height, room.height))
                    if let smaller = AXValueCreate(.cgSize, &fitted) {
                        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, smaller)
                    }
                }
            }
        }
        guard let value = AXValueCreate(.cgPoint, &point) else { return false }
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success
    }

    private static func contains(_ desk: DeskFrame, _ point: CGPoint) -> Bool {
        point.x >= desk.x && point.x < desk.x + desk.width && point.y >= desk.y && point.y < desk.y + desk.height
    }

    /// Document windows and dialogs. Menus, tooltips and panels of the system are not windows an
    /// agent opened.
    private static let subroles: Set<String> = [kAXStandardWindowSubrole, kAXDialogSubrole, kAXFloatingWindowSubrole]
    private static let inset = 48.0
    /// Below the desk display's own menu bar.
    private static let menuBarClearance = 56.0
    private static let stepSize = 28.0
    private static let steps = 8
}
