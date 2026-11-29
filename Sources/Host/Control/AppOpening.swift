// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import Foundation

/// Opens apps for agents behind the person's app, and knows which apps take the front when they
/// open, so Front Desk never opens those.
///
/// macOS keeps an app opened with activation off behind the person's app: the window server refuses
/// the app's own requests to come forward (they arrive with no right to activate, or before it has
/// a window). Two kinds of request still get through, and nothing outside the app can stop them: an
/// app that asks to come forward before its first window appears is let forward as that window
/// appears, and so is one that asks through `NSRunningApplication`. Chromium does the first whenever
/// it opens a new window, so every app built on it does: Electron apps (Slack), Chromium browsers
/// (Chrome, with a new window) and apps that embed it. An app opened hidden is worse, not better:
/// it shows itself when it asks. So the only way to leave the person's front alone is not to open
/// such an app, and to learn the ones nothing in their bundle gives away.
///
/// After each open, the app is watched for `Timing.launchWatch`. If it comes forward and the person
/// did not bring it there, it is remembered (in `opens-in-front.json`, so it is never opened again)
/// and the person's app is given the front back once. That is the only time Front Desk activates
/// anything for an open, and it is a failure to be logged, not a route.
@MainActor
final class AppOpening {
    private let store: URL
    private var learned: Set<String>
    private var watches: [Int32: any NSObjectProtocol] = [:]

    init(store: URL) {
        self.store = store
        learned = Self.load(store)
    }

    /// Whether `app` brings itself to the front when it opens: it embeds Chromium, or Front Desk saw
    /// it come forward after opening it.
    func opensInFront(_ app: App) -> Bool {
        if learned.contains(Self.key(app)) { return true }
        return Self.bundleURL(of: app).map(Self.embedsChromium) ?? false
    }

    /// Opens `app` with activation off and not hidden, and watches whether it comes forward anyway.
    func open(_ app: App) async throws(EngineError) -> App {
        guard let url = Self.bundleURL(of: app) else { throw .refused(.appNotFound) }
        let person = NSWorkspace.shared.frontmostApplication
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.hides = false
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false
        let running: NSRunningApplication
        do {
            running = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        } catch {
            Log.engine.error("Could not open an app: \(String(describing: error), privacy: .public)")
            throw .refused(.appNotFound)
        }
        watch(running, app: app, person: person)
        return App(
            pid: running.processIdentifier, name: running.localizedName ?? app.name,
            bundleID: running.bundleIdentifier ?? app.bundleID, path: url.path(percentEncoded: false))
    }

    // Watching an opened app.

    private func watch(_ running: NSRunningApplication, app: App, person: NSRunningApplication?) {
        let pid = running.processIdentifier
        guard watches[pid] == nil, person?.processIdentifier != pid else { return }
        watches[pid] = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let activated = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard activated?.processIdentifier == pid else { return }
            let taker = FrontTaker.of(sinceClick: Self.sinceClick(), sinceModifier: Self.sinceModifier())
            MainActor.assumeIsolated { self?.cameForward(app, pid: pid, taker: taker, person: person) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Timing.launchWatch.timeInterval) { [weak self] in
            MainActor.assumeIsolated { self?.stopWatching(pid) }
        }
    }

    private func cameForward(_ app: App, pid: Int32, taker: FrontTaker, person: NSRunningApplication?) {
        stopWatching(pid)
        guard taker == .app else { return }
        learned.insert(Self.key(app))
        save()
        let returned = person.map { !$0.isTerminated && $0.activate(options: []) } ?? false
        Log.ui.error(
            "An app Front Desk opened came to the front by itself; it will not be opened again, and the user's app was \(returned ? "given the front back" : "not available to give it back", privacy: .public)"
        )
    }

    private func stopWatching(_ pid: Int32) {
        guard let observer = watches.removeValue(forKey: pid) else { return }
        NSWorkspace.shared.notificationCenter.removeObserver(observer)
    }

    /// The person's last mouse button press, by the window server's hardware clock.
    nonisolated private static func sinceClick() -> Duration? {
        let types: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        return types.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min()
            .map { .seconds($0) }
    }

    /// The person's last modifier key change: ⌘-Tab switches apps as ⌘ is let go.
    nonisolated private static func sinceModifier() -> Duration? {
        .seconds(CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .flagsChanged))
    }

    // What is known about an app.

    /// Whether a framework in the bundle is Chromium (Electron's, a browser's or an embedded one):
    /// each ships Chromium's resource pack under that name.
    nonisolated static func embedsChromium(_ bundle: URL) -> Bool {
        let frameworks = bundle.appending(path: "Contents/Frameworks", directoryHint: .isDirectory)
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: frameworks.path(percentEncoded: false))
        } catch {
            return false
        }
        return names.contains { name in
            name.hasSuffix(".framework")
                && FileManager.default.fileExists(
                    atPath: frameworks.appending(path: "\(name)/Resources/chrome_100_percent.pak").path(
                        percentEncoded: false))
        }
    }

    nonisolated static func bundleURL(of app: App) -> URL? {
        if let path = app.path { return URL(fileURLWithPath: path, isDirectory: true) }
        return app.bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    }

    nonisolated static func key(_ app: App) -> String { app.bundleID ?? app.path ?? app.name }

    private struct Saved: Codable {
        var apps: [String]
    }

    nonisolated private static func load(_ store: URL) -> Set<String> {
        guard FileManager.default.fileExists(atPath: store.path(percentEncoded: false)) else { return [] }
        do {
            return Set(try JSONDecoder().decode(Saved.self, from: Data(contentsOf: store)).apps)
        } catch {
            Log.engine.error(
                "Could not read the apps that open in front: \(String(describing: error), privacy: .public)")
            return []
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(
                at: store.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(Saved(apps: learned.sorted())).write(to: store, options: .atomic)
        } catch {
            Log.engine.error(
                "Could not save the apps that open in front: \(String(describing: error), privacy: .public)")
        }
    }
}
