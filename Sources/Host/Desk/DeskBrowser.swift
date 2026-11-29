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
/// Developer tools use a connection inherited at launch. The agents’ profile starts signed out.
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
        guard let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
            let executable = Bundle(url: chrome)?.executableURL
        else { return nil }
        do {
            try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        } catch {
            Log.desk.error("The agents' browser profile can't be prepared")
            return nil
        }
        let window = frame(on: desk)
        let channel: DevToolsChannel
        do {
            channel = try DevToolsChannel(
                executable: executable,
                arguments: [
                    "--user-data-dir=\(profile.absoluteURL.path(percentEncoded: false))",
                    "--no-startup-window",
                    "--no-first-run",
                    "--no-default-browser-check",
                    "--remote-debugging-pipe",
                    "--window-position=\(Int(window.x)),\(Int(window.y))",
                    "--window-size=\(Int(window.width)),\(Int(window.height))",
                ])
        } catch {
            if case .spawn(let status) = error {
                Log.desk.error("The agents' browser did not start (status \(status, privacy: .public))")
            }
            return nil
        }
        let pid = channel.pid
        guard await channel.send("Browser.getVersion") != nil,
            let running = NSRunningApplication(processIdentifier: pid)
        else {
            await channel.end()
            return nil
        }
        let browser = DeskBrowser(
            app: App(
                pid: pid, name: running.localizedName ?? "Google Chrome", bundleID: bundleID,
                path: chrome.absoluteURL.path(percentEncoded: false)),
            running: running, channel: channel)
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

    /// Closes every window and reaps the browser process.
    func quit() async {
        _ = await channel.send("Browser.close")
        await channel.end()
    }

    /// The browser window's frame on a desk display: inside it, below its menu bar.
    private static func frame(on desk: DeskFrame) -> DeskFrame {
        DeskFrame(x: desk.x + 48, y: desk.y + 56, width: desk.width - 96, height: desk.height - 104)
    }

    private static func pause(_ duration: Duration) async {
        do {
            try await Task.sleep(for: duration)
        } catch {
            return
        }
    }
}
