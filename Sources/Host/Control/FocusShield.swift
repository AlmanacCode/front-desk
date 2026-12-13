// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import ApplicationServices
import Core
import CoreGraphics
import Darwin
import Foundation
import Wire
import os

/// Proactive window-server shield that keeps the person's frontmost app and keyboard undisturbed
/// while agents drive background macOS apps.
///
/// Four lightweight event taps work together whenever at least one background app is watched:
/// 1. System process-notification tap (event 21): drops `keyFocusTaken` to the user's front app
///    and calls `SLPSReleaseKeyFocusWithID` when a background app or its ViewBridge panel steals
///    key focus.
/// 2. System keystroke reroute tap: catches physical user keystrokes misdirected to a watched
///    background app or its remote panel and posts them directly to the user's frontmost app.
/// 3. Per-PID AppKit-defined tap (event 13): suppresses deactivation and key/main resignation on
///    watched background apps so their menus and controls stay responsive behind the user's work.
/// 4. Per-PID mouse tap: suppresses outside clicks so user clicks in their own app do not dismiss
///    an open menu inside a background app.
///
/// All private window-server symbols are resolved dynamically; if any symbol is unavailable on a
/// future macOS release, the shield degrades safely to no-op for that path.
final class FocusShield: Sendable {
    private typealias MainConnectionFn = @convention(c) () -> UInt32
    private typealias ReleaseFocusWithIDFn = @convention(c) (Int32) -> Int32
    private typealias UpdateGateFn = @convention(c) (UInt32) -> Int32

    private struct WindowServerCalls: Sendable {
        let connection: UInt32
        let releaseKeyFocusWithID: ReleaseFocusWithIDFn
        let disableUpdate: UpdateGateFn?
        let reenableUpdate: UpdateGateFn?
    }

    private struct TapBox: @unchecked Sendable {
        let port: CFMachPort
        let source: CFRunLoopSource
    }

    private struct PidTaps: Sendable {
        let appKit: TapBox?
        let mouse: TapBox?
    }

    private struct Shared: Sendable {
        var started = false
        var runLoop: RunLoopBox?
        var systemNotify: TapBox?
        var keyReroute: TapBox?
        var perPid: [Int32: PidTaps] = [:]
        var watched: [Int32: ContinuousClock.Instant] = [:]
        var frontPID: Int32?
        var panels = PanelFocusHistory()
        var windowOwners: [Int32: Int32] = [:]
        var responsibleCache: [Int32: Int32] = [:]
        var names: [Int32: String] = [:]
    }

    private struct RunLoopBox: @unchecked Sendable {
        let loop: CFRunLoop
    }

    private static let eventTypeProcessNotification: UInt32 = 21
    private static let eventTypeAppKitDefined: UInt32 = 13

    private static let fieldTargetPID = CGEventField(rawValue: 40)
    private static let fieldWindowID = CGEventField(rawValue: 51)
    private static let fieldCPSSubtype = CGEventField(rawValue: 64)
    private static let fieldFocusTheftID = CGEventField(rawValue: 71)
    private static let fieldAppKitSubtype = CGEventField(rawValue: 99)

    /// Marker stamped on user keys we reroute so we never reroute the same event twice.
    private static let reroutedMarker: Int64 = 0x4644_5245_524F_5554

    private static let mouseSuppressionMask: CGEventMask = [
        CGEventType.leftMouseDown,
        .leftMouseUp,
        .leftMouseDragged,
        .rightMouseDown,
        .rightMouseUp,
        .rightMouseDragged,
        .otherMouseDown,
        .otherMouseUp,
        .otherMouseDragged,
    ].reduce(0) { $0 | (1 << $1.rawValue) }

    private static let keyRerouteMask: CGEventMask = [
        CGEventType.keyDown,
        .keyUp,
        .flagsChanged,
    ].reduce(0) { $0 | (1 << $1.rawValue) }

    private static let windowServer: WindowServerCalls? = {
        guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
            let mainConnSym = dlsym(skyLight, "SLSMainConnectionID"),
            let releaseSym = dlsym(skyLight, "SLPSReleaseKeyFocusWithID")
        else { return nil }
        let conn = unsafeBitCast(mainConnSym, to: MainConnectionFn.self)()
        guard conn != 0 else { return nil }
        let disable = dlsym(skyLight, "SLSDisableUpdate").map { unsafeBitCast($0, to: UpdateGateFn.self) }
        let reenable = dlsym(skyLight, "SLSReenableUpdate").map { unsafeBitCast($0, to: UpdateGateFn.self) }
        return WindowServerCalls(
            connection: conn,
            releaseKeyFocusWithID: unsafeBitCast(releaseSym, to: ReleaseFocusWithIDFn.self),
            disableUpdate: disable,
            reenableUpdate: reenable)
    }()

    private let hostPID = getpid()
    private let shared = OSAllocatedUnfairLock(initialState: Shared())

    var panelFocus: PanelFocusSummary? { shared.withLock { $0.panels.summary } }

    /// Updates the user's current ordinary frontmost application.
    func setFrontApp(_ pid: Int32?) {
        shared.withLock {
            if $0.frontPID != pid { $0.panels.invalidate() }
            $0.frontPID = pid
        }
    }

    /// Marks `pids` as agent-controlled until `until`, installing per-PID taps on the shield's run
    /// loop when needed and pruning expired entries.
    func watch(_ pids: Set<Int32>, until: ContinuousClock.Instant) {
        let now = ContinuousClock.now
        let (loop, added, removed) = shared.withLock { state -> (RunLoopBox?, [Int32], [Int32]) in
            var added: [Int32] = []
            for pid in pids where pid > 0 && pid != hostPID {
                if state.watched[pid] == nil { added.append(pid) }
                state.watched[pid] = until
            }
            var removed: [Int32] = []
            for (pid, expiry) in state.watched where expiry <= now {
                state.watched.removeValue(forKey: pid)
                removed.append(pid)
            }
            return (state.runLoop, added, removed)
        }
        guard let loop, !added.isEmpty || !removed.isEmpty else { return }
        CFRunLoopPerformBlock(loop.loop, CFRunLoopMode.commonModes.rawValue) { [self] in
            for pid in removed { removePerPidTaps(for: pid) }
            for pid in added { installPerPidTaps(for: pid) }
        }
        CFRunLoopWakeUp(loop.loop)
    }

    /// Releases all watched PIDs (called on Stop or shutdown) and tears down per-PID taps.
    func clearWatched() {
        let (loop, pids) = shared.withLock { state -> (RunLoopBox?, [Int32]) in
            let pids = Array(state.watched.keys)
            state.panels.invalidate()
            state.watched.removeAll()
            state.windowOwners.removeAll()
            return (state.runLoop, pids)
        }
        guard let loop, !pids.isEmpty else { return }
        CFRunLoopPerformBlock(loop.loop, CFRunLoopMode.commonModes.rawValue) { [self] in
            for pid in pids { removePerPidTaps(for: pid) }
        }
        CFRunLoopWakeUp(loop.loop)
    }

    /// Freezes window-server compositing around a brief focus/activation dance so no flicker shows.
    func withUpdatesDisabled<T>(_ body: () -> T) -> T {
        guard let ws = Self.windowServer, let disable = ws.disableUpdate, let reenable = ws.reenableUpdate else {
            return body()
        }
        _ = disable(ws.connection)
        defer { _ = reenable(ws.connection) }
        return body()
    }

    /// Starts or stops the shield according to Accessibility trust and prunes expired watches.
    func refresh(trusted: Bool) {
        guard trusted else {
            end()
            return
        }
        let shouldStart = shared.withLock { state -> Bool in
            if state.started { return false }
            state.started = true
            return true
        }
        if shouldStart {
            startThread()
        } else {
            pruneExpired()
        }
    }

    /// Stops all taps and ends the shield thread.
    func end() {
        let (loop, systemNotify, keyReroute, perPid) = shared.withLock {
            state -> (RunLoopBox?, TapBox?, TapBox?, [PidTaps]) in
            defer {
                state.started = false
                state.runLoop = nil
                state.systemNotify = nil
                state.keyReroute = nil
                state.perPid.removeAll()
                state.panels.invalidate()
                state.watched.removeAll()
                state.windowOwners.removeAll()
            }
            return (state.runLoop, state.systemNotify, state.keyReroute, Array(state.perPid.values))
        }
        if let systemNotify { CFMachPortInvalidate(systemNotify.port) }
        if let keyReroute { CFMachPortInvalidate(keyReroute.port) }
        for pair in perPid {
            if let appKit = pair.appKit { CFMachPortInvalidate(appKit.port) }
            if let mouse = pair.mouse { CFMachPortInvalidate(mouse.port) }
        }
        if let loop { CFRunLoopStop(loop.loop) }
    }

    private func pruneExpired() {
        let now = ContinuousClock.now
        let (loop, expired) = shared.withLock { state -> (RunLoopBox?, [Int32]) in
            var expired: [Int32] = []
            for (pid, expiry) in state.watched where expiry <= now {
                state.watched.removeValue(forKey: pid)
                expired.append(pid)
            }
            return (state.runLoop, expired)
        }
        guard let loop, !expired.isEmpty else { return }
        CFRunLoopPerformBlock(loop.loop, CFRunLoopMode.commonModes.rawValue) { [self] in
            for pid in expired { removePerPidTaps(for: pid) }
        }
        CFRunLoopWakeUp(loop.loop)
    }

    private func startThread() {
        let thread = Thread { [self] in run() }
        thread.name = "focus shield tap"
        thread.start()
    }

    private func run() {
        guard let loop = CFRunLoopGetCurrent() else {
            shared.withLock { $0.started = false }
            return
        }
        let refcon = Unmanaged.passUnretained(self).toOpaque()

        let notifyMask: CGEventMask = 1 << Self.eventTypeProcessNotification
        let notifyTap = CGEvent.tapCreate(
            tap: .cgAnnotatedSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: notifyMask,
            callback: processNotificationCallback,
            userInfo: refcon
        ).flatMap { port -> TapBox? in
            guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
                CFMachPortInvalidate(port)
                return nil
            }
            CFRunLoopAddSource(loop, source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            return TapBox(port: port, source: source)
        }

        let keyTap = CGEvent.tapCreate(
            tap: .cgAnnotatedSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: Self.keyRerouteMask,
            callback: keyRerouteCallback,
            userInfo: refcon
        ).flatMap { port -> TapBox? in
            guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
                CFMachPortInvalidate(port)
                return nil
            }
            CFRunLoopAddSource(loop, source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            return TapBox(port: port, source: source)
        }

        guard notifyTap != nil || keyTap != nil else {
            Log.ui.error("macOS refused to create the focus shield taps")
            shared.withLock { $0.started = false }
            return
        }

        let loopBox = RunLoopBox(loop: loop)
        let initialWatched = shared.withLock { state -> [Int32] in
            state.runLoop = loopBox
            state.systemNotify = notifyTap
            state.keyReroute = keyTap
            return Array(state.watched.keys)
        }
        for pid in initialWatched { installPerPidTaps(for: pid) }
        Log.ui.info("Started the focus shield")
        CFRunLoopRun()
        Log.ui.info("Ended the focus shield")
    }

    private func installPerPidTaps(for pid: Int32) {
        let alreadyInstalled = shared.withLock { $0.perPid[pid] != nil }
        guard !alreadyInstalled, let loop = CFRunLoopGetCurrent() else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()

        let appKitMask: CGEventMask = 1 << Self.eventTypeAppKitDefined
        let appKitTap = CGEvent.tapCreateForPid(
            pid: pid,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: appKitMask,
            callback: perPidAppKitCallback,
            userInfo: refcon
        ).flatMap { port -> TapBox? in
            guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
                CFMachPortInvalidate(port)
                return nil
            }
            CFRunLoopAddSource(loop, source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            return TapBox(port: port, source: source)
        }

        let mouseTap = CGEvent.tapCreateForPid(
            pid: pid,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: Self.mouseSuppressionMask,
            callback: perPidMouseCallback,
            userInfo: refcon
        ).flatMap { port -> TapBox? in
            guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
                CFMachPortInvalidate(port)
                return nil
            }
            CFRunLoopAddSource(loop, source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            return TapBox(port: port, source: source)
        }

        if appKitTap != nil || mouseTap != nil {
            shared.withLock { $0.perPid[pid] = PidTaps(appKit: appKitTap, mouse: mouseTap) }
        }
    }

    private func removePerPidTaps(for pid: Int32) {
        let removed = shared.withLock { $0.perPid.removeValue(forKey: pid) }
        guard let removed, let loop = CFRunLoopGetCurrent() else { return }
        if let appKit = removed.appKit {
            CFRunLoopRemoveSource(loop, appKit.source, .commonModes)
            CFMachPortInvalidate(appKit.port)
        }
        if let mouse = removed.mouse {
            CFRunLoopRemoveSource(loop, mouse.source, .commonModes)
            CFMachPortInvalidate(mouse.port)
        }
    }

    fileprivate func handleProcessNotification(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            shared.withLock { state in
                state.panels.invalidate()
                if let port = state.systemNotify?.port { CGEvent.tapEnable(tap: port, enable: true) }
            }
            return Unmanaged.passUnretained(event)
        }
        let subtype = Self.fieldCPSSubtype.map { event.getIntegerValueField($0) } ?? -1
        let targetPID = Self.fieldTargetPID.map { Int32(event.getIntegerValueField($0)) } ?? -1
        let theftID = Self.fieldFocusTheftID.map { Int32(event.getIntegerValueField($0)) } ?? -1
        let change = subtype == FocusShieldRule.ProcessNotification.keyFocusChanged
        let (frontPID, watched, _) = activeSnapshot(focusChange: change ? (theftID, targetPID) : nil)
        let action = FocusShieldRule.processNotification(
            subtype: subtype,
            targetPID: targetPID,
            focusTheftID: theftID,
            frontPID: frontPID,
            watched: watched,
            responsibleOf: { responsibleProcess($0) })
        switch action {
        case .pass:
            if change, theftID > 0,
                let frontPID, !watched.isEmpty, executableName(targetPID) == "ViewBridgeAuxiliary"
            {
                let panel = SharedPanelFocus(
                    bridge: targetPID, token: theftID, front: frontPID, watched: watched,
                    deadline: .now + Timing.keyboardGiveBack)
                panel.check { [weak self] in
                    guard let self else { return (nil, []) }
                    let snapshot = activeSnapshot()
                    return (snapshot.token, snapshot.watched)
                } release: { [weak self] token in
                    guard self?.shared.withLock({ $0.panels.confirm(token) }) == true else { return }
                    Self.releaseFocus(token)
                }
            }
            return Unmanaged.passUnretained(event)
        case .drop:
            return nil
        case .releaseFocusTheft(let id):
            Self.releaseFocus(id)
            return nil
        }
    }

    private static func releaseFocus(_ token: Int32) {
        guard let ws = windowServer else { return }
        let rc = ws.releaseKeyFocusWithID(token)
        if rc != 0 { Log.ui.error("Could not release background key focus (rc=\(rc, privacy: .public))") }
    }

    fileprivate func handleKeyReroute(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            shared.withLock { state in
                if let port = state.keyReroute?.port { CGEvent.tapEnable(tap: port, enable: true) }
            }
            return Unmanaged.passUnretained(event)
        }
        let marker = event.getIntegerValueField(.eventSourceUserData)
        if marker == Self.reroutedMarker { return Unmanaged.passUnretained(event) }
        let source = Int32(event.getIntegerValueField(.eventSourceUnixProcessID))
        let targetPID = Self.fieldTargetPID.map { Int32(event.getIntegerValueField($0)) } ?? -1
        let isUser = EventOrigin.isUser(
            source: source,
            marker: marker,
            hostPID: hostPID,
            target: targetPID,
            parentOf: { ProcessAncestry.parentProcess($0) },
            nameOf: { executableName($0) })
        let (frontPID, watched, _) = activeSnapshot()
        switch FocusShieldRule.keyEvent(
            isUserKey: isUser,
            targetPID: targetPID,
            frontPID: frontPID,
            watched: watched,
            responsibleOf: { responsibleProcess($0) })
        {
        case .pass:
            return Unmanaged.passUnretained(event)
        case .rerouteToFront(let destPID):
            if let copy = event.copy() {
                copy.setIntegerValueField(.eventSourceUserData, value: Self.reroutedMarker)
                copy.postToPid(destPID)
                return nil
            }
            return Unmanaged.passUnretained(event)
        }
    }

    fileprivate func handlePerPidAppKit(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            reenablePerPidTaps()
            return Unmanaged.passUnretained(event)
        }
        let subtype = Self.fieldAppKitSubtype.map { event.getIntegerValueField($0) } ?? -1
        let targetPID = Self.fieldTargetPID.map { Int32(event.getIntegerValueField($0)) } ?? -1
        let (frontPID, watched, _) = activeSnapshot()
        if FocusShieldRule.shouldDropAppKitEvent(
            subtype: subtype, pid: targetPID, frontPID: frontPID, watched: watched)
        {
            return nil
        }
        return Unmanaged.passUnretained(event)
    }

    fileprivate func handlePerPidMouse(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            reenablePerPidTaps()
            return Unmanaged.passUnretained(event)
        }
        let marker = event.getIntegerValueField(.eventSourceUserData)
        let own = EventOrigin.ownMarkers.contains(marker)
        let targetPID = Self.fieldTargetPID.map { Int32(event.getIntegerValueField($0)) } ?? -1
        let windowID = Self.fieldWindowID.map { Int32(event.getIntegerValueField($0)) } ?? -1
        let (frontPID, watched, _) = activeSnapshot()
        let ownerPID = windowID > 0 ? windowOwner(of: windowID) : nil
        if FocusShieldRule.shouldDropOutsideMouseEvent(
            pid: targetPID,
            windowOwnerPID: ownerPID,
            frontPID: frontPID,
            watched: watched,
            isOwnSyntheticEvent: own)
        {
            return nil
        }
        return Unmanaged.passUnretained(event)
    }

    private func activeSnapshot(
        focusChange: (Int32, Int32)? = nil
    ) -> (frontPID: Int32?, watched: Set<Int32>, token: Int32?) {
        let now = ContinuousClock.now
        return shared.withLock { state in
            let live = Set(state.watched.compactMap { $0.value > now ? $0.key : nil })
            if let (token, target) = focusChange { state.panels.changed(token: token, target: target, at: now) }
            return (state.frontPID, live, state.panels.token)
        }
    }

    private func reenablePerPidTaps() {
        shared.withLock { state in
            for pair in state.perPid.values {
                if let appKit = pair.appKit { CGEvent.tapEnable(tap: appKit.port, enable: true) }
                if let mouse = pair.mouse { CGEvent.tapEnable(tap: mouse.port, enable: true) }
            }
        }
    }

    private func responsibleProcess(_ pid: Int32) -> Int32? {
        guard pid > 0 else { return nil }
        if let cached = shared.withLock({ $0.responsibleCache[pid] }) {
            return cached > 0 ? cached : nil
        }
        let resolved = ProcessAncestry.responsibleProcess(pid)
        shared.withLock { state in
            if state.responsibleCache.count > 256 { state.responsibleCache.removeAll() }
            state.responsibleCache[pid] = resolved ?? -1
        }
        return resolved
    }

    private func executableName(_ pid: Int32) -> String? {
        guard pid > 0 else { return nil }
        if let cached = shared.withLock({ $0.names[pid] }) { return cached }
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let path = String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let name = URL(filePath: path).lastPathComponent
        shared.withLock { state in
            if state.names.count > 256 { state.names.removeAll() }
            state.names[pid] = name
        }
        return name
    }

    private func windowOwner(of windowID: Int32) -> Int32? {
        if let cached = shared.withLock({ $0.windowOwners[windowID] }) {
            return cached > 0 ? cached : nil
        }
        let ids = [CGWindowID(windowID)] as CFArray
        guard let list = CGWindowListCreateDescriptionFromArray(ids) as? [NSDictionary],
            let entry = list.first,
            let number = entry[kCGWindowOwnerPID as String] as? NSNumber
        else { return nil }
        let owner = number.int32Value
        shared.withLock { state in
            if state.windowOwners.count > 256 { state.windowOwners.removeAll() }
            state.windowOwners[windowID] = owner
        }
        return owner
    }
}

private func processNotificationCallback(
    proxy _: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    return Unmanaged<FocusShield>.fromOpaque(userInfo).takeUnretainedValue().handleProcessNotification(type, event)
}

private func keyRerouteCallback(
    proxy _: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    return Unmanaged<FocusShield>.fromOpaque(userInfo).takeUnretainedValue().handleKeyReroute(type, event)
}

private func perPidAppKitCallback(
    proxy _: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    return Unmanaged<FocusShield>.fromOpaque(userInfo).takeUnretainedValue().handlePerPidAppKit(type, event)
}

private func perPidMouseCallback(
    proxy _: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    return Unmanaged<FocusShield>.fromOpaque(userInfo).takeUnretainedValue().handlePerPidMouse(type, event)
}
