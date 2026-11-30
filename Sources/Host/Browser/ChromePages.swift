// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import Wire

/// `open <url>` on the Mac: a new window of the person's Chrome, made by Front Desk's Chrome
/// extension with `focused: false`. Chrome shows such a window inactive, so macOS leaves the
/// person's app in front; a window made through Chrome's menus or shortcuts would take it.
enum ChromePages {
    static let bundleID = "com.google.Chrome"

    static func open(
        _ url: String, vet: @Sendable (App) async throws -> Void, browser: BrowserBridge
    ) async throws -> (app: App, window: Int) {
        guard let chrome = await running() else { throw CallError.chromeExtensionMissing }
        try await vet(chrome)
        let before = await AppReader.windows(chrome.pid).windows
        switch await browser.open(OpenPage(url: url), timeout: BrowserTiming.answer) {
        case .notConnected, .notTaken:
            throw CallError.chromeExtensionMissing
        case .unanswered:
            throw CallError.pageUnanswered
        case .answered(let answer):
            guard let made = answer.window else {
                throw CallError.pageRefused(reason: answer.error ?? "no window")
            }
            guard let number = await window(made, of: chrome.pid, notIn: before) else {
                throw CallError.pageWindowMissing
            }
            return (chrome, number)
        }
    }

    @MainActor
    private static func runningChrome() -> App? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
            return nil
        }
        return App(
            pid: app.processIdentifier, name: app.localizedName ?? "Google Chrome", bundleID: bundleID,
            path: app.bundleURL?.path(percentEncoded: false))
    }

    private static func running() async -> App? {
        await MainActor.run { runningChrome() }
    }

    /// The window Chrome made: a window Accessibility did not list before, at the frame the
    /// extension reported (Chrome's window bounds and Accessibility's frames are both global
    /// points), or the only new one.
    private static func window(_ made: BrowserWindow, of pid: Int32, notIn before: Set<Int>) async -> Int? {
        let clock = ContinuousClock()
        let started = clock.now
        while clock.now - started < BrowserTiming.windowAppears {
            let windows = await AppReader.windows(pid)
            let new = windows.windows.subtracting(before)
            if let match = new.first(where: { windows.frames[$0].map { matches($0, made) } ?? false }) {
                return match
            }
            if new.count == 1, let only = new.first { return only }
            do {
                try await Task.sleep(for: BrowserTiming.windowPoll)
            } catch {
                return nil
            }
        }
        return nil
    }

    private static func matches(_ frame: Rect, _ made: BrowserWindow) -> Bool {
        abs(frame.x - Double(made.left)) <= 2 && abs(frame.y - Double(made.top)) <= 2
            && abs(frame.width - Double(made.width)) <= 2 && abs(frame.height - Double(made.height)) <= 2
    }
}
