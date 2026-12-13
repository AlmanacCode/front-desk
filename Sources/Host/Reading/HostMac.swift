// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import Darwin

/// The host's side of a call, beside the engine.
enum HostMac {
    @MainActor
    static func access(tap: UserActivityTap, keeper: KeyboardKeeper, opening: AppOpening) -> MacAccess {
        var access = MacAccess(
            focus: { await AppReader.focus($0) },
            focusedWindow: { await AppReader.focusedWindow($0) },
            watchSettle: { pid throws(EngineError) in
                guard let watch = await AppReader.onQueue({ SettleWatch(pid: pid) }) else { throw .appUnavailable }
                return SettleWait { await watch.wait(until: $0) }
            },
            keyboard: keeper.keyboard,
            macState: { MacStatus.current() },
            lastUserInput: { tap.lastInput(inApp: $0) },
            lastUserInputAnywhere: { tap.lastInputAnywhere() },
            windows: { await AppReader.windows($0) },
            runningApps: {
                await MainActor.run {
                    NSWorkspace.shared.runningApplications.compactMap { app in
                        guard app.activationPolicy == .regular, let name = app.localizedName else { return nil }
                        return App(
                            pid: app.processIdentifier, name: name, bundleID: app.bundleIdentifier,
                            path: app.bundleURL?.path(percentEncoded: false))
                    }
                }
            },
            launch: { app throws(EngineError) in try await opening.open(app) },
            opensInFront: { await opening.opensInFront($0) },
            runningApp: { pid in
                await MainActor.run {
                    if let app = NSRunningApplication(processIdentifier: pid), let id = app.bundleIdentifier {
                        return App(pid: pid, name: app.localizedName ?? id, bundleID: id)
                    }
                    // The authentication agent can run from a system bundle without regular app metadata.
                    var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
                    guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
                    let path = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self)
                    guard path.hasPrefix("/System/Library/"),
                        path.hasSuffix("/coreautha.bundle/Contents/MacOS/coreautha")
                    else { return nil }
                    return App(
                        pid: pid, name: "macOS security prompts", bundleID: "com.apple.LocalAuthentication.UIAgent")
                }
            },
            isHidden: { pid in
                await MainActor.run { NSRunningApplication(processIdentifier: pid)?.isHidden == true }
            },
            pointsMiss: { window in
                let placement = WindowList.pointsMiss(window)
                if placement == .notOnScreen, await AppReader.isMinimized(window) == true { return .minimized }
                return placement
            },
            prepareMenu: { app, window in
                guard app.bundleID == "com.apple.Preview" else { return true }
                guard window.pid == app.pid else { return false }
                return await AppReader.onQueue { PreviewMenu.bind(window) }
            },
            modalWindow: { await AppReader.modalWindow($0) },
            windowExists: { WindowList.exists($0.number, ownedBy: $0.pid) },
            onScreenWindows: { pid in
                Set(WindowList.onScreen().lazy.filter { $0.pid == pid && $0.layer == 0 }.map(\.number))
            },
            clipboard: GeneralPasteboard.clipboard,
            lastKeyDown: {
                let keys = LastInputAnywhere.hardwareCounters(for: [.keyDown])
                return LastInputAnywhere.latestHardware(keys, now: .now)?.at
            },
            personIdle: {
                // Hardware input only: agents' events are posted to processes and never reach the
                // HID system state. Every input event type (C's kCGAnyInputEventType).
                guard let any = CGEventType(rawValue: ~0) else { return nil }
                let seconds = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: any)
                return seconds.isFinite && seconds >= 0 ? .milliseconds(Int(seconds * 1000)) : nil
            },
            unapprovedLaunchPath: { app in
                await MainActor.run { FirstOpen.unapprovedPath(app) }
            },
            lastUserInputInWindow: { tap.lastInput(inWindow: $0) },
            frontmostApp: { NSWorkspace.shared.frontmostApplication?.processIdentifier })
        access.documentWindow = { try await AppReader.documentWindow($0, path: $1) }
        return access
    }
}
