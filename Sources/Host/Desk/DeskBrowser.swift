// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import ApplicationServices
import Core
import Foundation
import Wire

/// The agents' own browser on the desk: a second Google Chrome process with a profile of its own,
/// never the person's. It starts with no window and opens each one through its developer tools,
/// in the background and at the desk's frame, so it never comes in front of the person's app and
/// never shares a key window with the person's own Chrome.
///
/// Its developer tools listen on a local port the browser picks. Any process of this user could
/// reach that port; the profile is the agents' alone and starts signed out. A release would use
/// the pipe Chrome offers instead, which needs the host to start Chrome as its own child.
@MainActor
final class DeskBrowser {
    static let bundleID = "com.google.Chrome"

    let app: App
    private let running: NSRunningApplication
    private let channel: DevToolsChannel

    private init(app: App, running: NSRunningApplication, channel: DevToolsChannel) {
        self.app = app
        self.running = running
        self.channel = channel
    }

    var isRunning: Bool { !running.isTerminated }

    /// Starts the agents' browser and opens its first window on `desk`. Nil when Chrome is not
    /// installed or did not start its developer tools in time.
    static func start(profile: URL, desk: DeskFrame) async -> DeskBrowser? {
        guard let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let portFile = profile.appending(path: "DevToolsActivePort")
        do {
            try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: portFile.path(percentEncoded: false)) {
                try FileManager.default.removeItem(at: portFile)
            }
        } catch {
            Log.desk.error("The agents' browser profile can't be prepared")
            return nil
        }
        let window = frame(on: desk)
        let configuration = NSWorkspace.OpenConfiguration()
        // Never in front, never hidden (AppKit unhides an app that activates itself), and a process
        // of its own beside the person's Chrome.
        configuration.activates = false
        configuration.hides = false
        configuration.createsNewApplicationInstance = true
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false
        configuration.arguments = [
            "--user-data-dir=\(profile.path(percentEncoded: false))",
            // Chrome shows its startup window with activation; every window comes through the
            // developer tools instead, in the background.
            "--no-startup-window",
            "--no-first-run",
            "--no-default-browser-check",
            "--remote-debugging-port=0",
            // Windows Chrome opens itself (a pop-up, a new window) get the desk's frame too.
            "--window-position=\(Int(window.x)),\(Int(window.y))",
            "--window-size=\(Int(window.width)),\(Int(window.height))",
        ]
        let running: NSRunningApplication
        do {
            running = try await NSWorkspace.shared.openApplication(at: chrome, configuration: configuration)
        } catch {
            Log.desk.error("The agents' browser did not start")
            return nil
        }
        guard let url = await devToolsURL(portFile, running: running) else {
            running.terminate()
            return nil
        }
        let pid = running.processIdentifier
        let browser = DeskBrowser(
            app: App(
                pid: pid, name: running.localizedName ?? "Google Chrome", bundleID: bundleID,
                path: chrome.path(percentEncoded: false)),
            running: running, channel: DevToolsChannel(url: url))
        // AppKit runs a launched app's open-application handling once its main thread first wakes,
        // and windows shown during that handling come forward with it. One read wakes it while the
        // browser has no window; the first window waits until the handling has run.
        await AppReader.onQueue {
            let _: [AXUIElement]? = AppReader.attribute(AppReader.application(pid), kAXWindowsAttribute)
        }
        await pause(DeskTiming.browserWake)
        guard await browser.openWindow(on: desk) else {
            await browser.quit()
            return nil
        }
        return browser
    }

    /// Opens a window at the desk's frame, in the background: it never takes the front.
    func openWindow(on desk: DeskFrame, url: String = "about:blank") async -> Bool {
        let window = Self.frame(on: desk)
        let result = await channel.send(
            "Target.createTarget",
            [
                "url": .string(url), "newWindow": .bool(true), "background": .bool(true),
                "left": .number(window.x), "top": .number(window.y), "width": .number(window.width),
                "height": .number(window.height),
            ])
        return result?["targetId"] != nil
    }

    /// Closes every window and quits: through the developer tools, then asked, then ended.
    func quit() async {
        _ = await channel.send("Browser.close")
        await channel.close()
        for step in 0..<3 where !running.isTerminated {
            if step == 1 { running.terminate() }
            if step == 2 { running.forceTerminate() }
            await Self.pause(DeskTiming.browserQuit)
        }
    }

    /// The browser window's frame on a desk display: inside it, below its menu bar.
    private static func frame(on desk: DeskFrame) -> DeskFrame {
        DeskFrame(x: desk.x + 48, y: desk.y + 56, width: desk.width - 96, height: desk.height - 104)
    }

    private static func devToolsURL(_ portFile: URL, running: NSRunningApplication) async -> URL? {
        let started = ContinuousClock.now
        while ContinuousClock.now - started < DeskTiming.browserPort, !running.isTerminated {
            if let contents = try? String(contentsOf: portFile, encoding: .utf8) {
                let lines = contents.split(separator: "\n").map(String.init)
                if lines.count >= 2, let port = Int(lines[0]) {
                    var components = URLComponents()
                    components.scheme = "ws"
                    components.host = "127.0.0.1"
                    components.port = port
                    components.path = lines[1]
                    if let url = components.url { return url }
                }
            }
            await pause(DeskTiming.browserPoll)
        }
        return nil
    }

    private static func pause(_ duration: Duration) async {
        do {
            try await Task.sleep(for: duration)
        } catch {
            return
        }
    }
}
