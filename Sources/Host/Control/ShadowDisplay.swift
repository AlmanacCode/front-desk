// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import CoreGraphics
import Foundation
import Observation
import ShadowDisplay

/// On-demand off-screen virtual display (`CGVirtualDisplay`) for cold-launching Chromium, Electron,
/// and other foreground-seeking desktop apps without flashing over the user's real monitor or
/// leaking into screen shares.
///
/// The virtual display stays dormant (zero extra displays) until an agent actually launches a
/// foreground-seeking app. It is positioned diagonally off the main screen's bottom-right corner so
/// the user's pointer never drifts into it, and tears itself down when all hosted apps quit, when
/// disabled in Settings, or when Front Desk quits.
@MainActor
@Observable
final class ShadowDisplay: NSObject {
    static let enabledKey = "frontDesk.shadowDisplay"
    static let defaultWidth: UInt32 = 1440
    static let defaultHeight: UInt32 = 900
    private static let hydratedNodeThreshold = 20

    private let defaults: UserDefaults
    private var handle: ShadowDisplayRef?
    private(set) var displayID: CGDirectDisplayID?
    private(set) var bounds: CGRect = .zero
    private(set) var hostedPIDs: Set<Int32> = []
    private var observingTermination = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init()
    }

    var isAvailable: Bool { ShadowDisplayAvailable() }

    var isEnabled: Bool {
        if defaults.object(forKey: Self.enabledKey) != nil {
            return defaults.bool(forKey: Self.enabledKey)
        }
        return true
    }

    /// True when the virtual display can host foreground-seeking desktop apps on demand.
    var canHost: Bool { isAvailable && isEnabled }

    var isActive: Bool { handle != nil && displayID != nil }

    func setEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.enabledKey)
        if !enabled { tearDown() }
    }

    /// Computes the diagonal corner origin for the shadow display relative to the main screen so
    /// the user's cursor cannot accidentally slide onto it from any edge.
    nonisolated static func cornerOrigin(for mainBounds: CGRect) -> (x: Int32, y: Int32) {
        let x = Int32((mainBounds.origin.x + mainBounds.size.width).rounded()) - 1
        let y = Int32((mainBounds.origin.y + mainBounds.size.height).rounded()) - 1
        return (x, y)
    }

    /// Ensures the virtual display exists and returns its global bounds, creating it lazily if needed.
    func ensureActive() async -> CGRect? {
        guard canHost else { return nil }
        if isActive, let id = displayID {
            bounds = readBounds(of: id)
            return bounds
        }
        let mainBounds = CGDisplayBounds(CGMainDisplayID())
        let origin = Self.cornerOrigin(for: mainBounds)
        var rawID: UInt32 = 0
        guard
            let created = ShadowDisplayCreate(
                Self.defaultWidth, Self.defaultHeight, origin.x, origin.y, &rawID),
            rawID != 0
        else {
            Log.ui.error("Could not create shadow virtual display")
            return nil
        }
        handle = created
        displayID = CGDirectDisplayID(rawID)
        startObservingTerminations()
        await pause(ShadowDisplayTiming.displaySettle)
        ShadowDisplaySetOrigin(rawID, origin.x, origin.y)
        await pause(ShadowDisplayTiming.pollInterval)
        bounds = readBounds(of: CGDirectDisplayID(rawID))
        Log.ui.info(
            "Shadow display ready: id=\(rawID, privacy: .public) bounds=(\(Int(self.bounds.origin.x), privacy: .public),\(Int(self.bounds.origin.y), privacy: .public) \(Int(self.bounds.width), privacy: .public)x\(Int(self.bounds.height), privacy: .public))"
        )
        return bounds
    }

    /// Moves a freshly launched app's window onto the Shadow Display, enables Chromium AX, delivers
    /// a brief activation pulse while off the user's main screen, and immediately restores the
    /// user's frontmost app.
    func hostLaunchedApp(
        _ running: NSRunningApplication,
        previousFront: NSRunningApplication?,
        front: FrontKeeper
    ) async {
        guard let shadowBounds = await ensureActive() else { return }
        let pid = running.processIdentifier
        hostedPIDs.insert(pid)

        let targetFrame = CGRect(
            x: shadowBounds.origin.x + 20,
            y: shadowBounds.origin.y + 20,
            width: min(1280, max(800, shadowBounds.width - 40)),
            height: min(820, max(600, shadowBounds.height - 40)))

        let appearDeadline = ContinuousClock.now + ShadowDisplayTiming.windowAppearTimeout
        let unhideFallbackAt = ContinuousClock.now + ShadowDisplayTiming.hiddenWindowTimeout
        var moved = false
        var unhid = false
        while ContinuousClock.now < appearDeadline {
            if running.isTerminated {
                hostedPIDs.remove(pid)
                pruneIfIdle()
                return
            }
            await AppReader.enableChromiumAccessibility(pid)
            if await AppReader.moveFirstWindow(of: pid, to: targetFrame) {
                moved = true
                if running.isHidden {
                    running.unhide()
                    unhid = true
                    _ = await AppReader.moveFirstWindow(of: pid, to: targetFrame)
                }
                break
            }
            if !unhid && running.isHidden && ContinuousClock.now >= unhideFallbackAt {
                running.unhide()
                unhid = true
            }
            if let previousFront, !previousFront.isTerminated, !previousFront.isActive {
                front.expect(previousFront.processIdentifier)
                previousFront.activate(options: [])
            }
            await pause(ShadowDisplayTiming.fastPoll)
        }

        if running.isHidden {
            running.unhide()
        }
        if moved {
            _ = await AppReader.moveFirstWindow(of: pid, to: targetFrame)
        }

        guard moved else {
            if let previousFront, !previousFront.isTerminated, !previousFront.isActive {
                front.expect(previousFront.processIdentifier)
                previousFront.activate(options: [])
            }
            return
        }

        // Brief hydration pulse while the window is already on the Shadow Display so Chromium
        // mounts and paints its WebContents + AXWebArea without flashing on the user's real monitor.
        front.expect(pid)
        running.activate(options: [])
        await pause(ShadowDisplayTiming.hydrationPulse)
        if let previousFront, !previousFront.isTerminated, previousFront.processIdentifier != pid {
            front.expect(previousFront.processIdentifier)
            previousFront.activate(options: [])
        }

        let hydrateDeadline = ContinuousClock.now + ShadowDisplayTiming.hydrationTimeout
        while ContinuousClock.now < hydrateDeadline {
            if running.isTerminated {
                hostedPIDs.remove(pid)
                pruneIfIdle()
                return
            }
            await AppReader.enableChromiumAccessibility(pid)
            let count = await AppReader.windowNodeCount(of: pid, limit: Self.hydratedNodeThreshold + 5)
            if count >= Self.hydratedNodeThreshold {
                Log.ui.info(
                    "Hydrated app pid=\(pid, privacy: .public) on shadow display (\(count, privacy: .public) AX nodes)")
                return
            }
            await pause(ShadowDisplayTiming.pollInterval)
        }
    }

    /// Destroys the virtual display immediately and clears hosted tracking.
    func tearDown() {
        hostedPIDs.removeAll()
        if let ref = handle {
            handle = nil
            displayID = nil
            bounds = .zero
            ShadowDisplayDestroy(ref)
            Log.ui.info("Shadow display torn down")
        }
    }

    func pruneIfIdle() {
        hostedPIDs = hostedPIDs.filter { pid in
            guard let app = NSRunningApplication(processIdentifier: pid) else { return false }
            return !app.isTerminated
        }
        if hostedPIDs.isEmpty && isActive {
            tearDown()
        }
    }

    private func startObservingTerminations() {
        guard !observingTermination else { return }
        observingTermination = true
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(appDidTerminate(_:)),
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil)
    }

    @objc private func appDidTerminate(_ note: Notification) {
        if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
            hostedPIDs.remove(app.processIdentifier)
        }
        pruneIfIdle()
    }

    private func readBounds(of id: CGDirectDisplayID) -> CGRect {
        var x = 0.0
        var y = 0.0
        var w = 0.0
        var h = 0.0
        ShadowDisplayGetBounds(UInt32(id), &x, &y, &w, &h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private func pause(_ duration: Duration) async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.asyncAfter(deadline: .now() + duration.timeInterval) {
                continuation.resume()
            }
        }
    }
}
