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
/// Each open is handed to `FrontKeeper` for `Timing.launchWatch`. If the app comes forward without
/// the person bringing it there, the person gets the front back and the app is remembered (in
/// `opens-in-front.json`), so it is never opened again.
@MainActor
final class AppOpening {
    private let store: URL
    private let front: FrontKeeper
    private let shadow: ShadowDisplay?
    private var learned: Set<String>

    init(store: URL, front: FrontKeeper, shadow: ShadowDisplay? = nil) {
        self.store = store
        self.front = front
        self.shadow = shadow
        learned = Self.load(store)
    }

    /// Whether `app` brings itself to the front when it opens without a Shadow Display to host it:
    /// it embeds Chromium, or Front Desk saw it come forward after opening it.
    func opensInFront(_ app: App) -> Bool {
        guard wouldOpenInFront(app) else { return false }
        return shadow?.canHost != true
    }

    func wouldOpenInFront(_ app: App) -> Bool {
        if learned.contains(Self.key(app)) { return true }
        return Self.bundleURL(of: app).map(Self.embedsChromium) ?? false
    }

    /// Opens `app` with activation off and not hidden, routing Chromium/Electron/foreground-seeking
    /// apps onto the off-screen Shadow Display when available so they never flash over the user's screen.
    func open(_ app: App) async throws(EngineError) -> App {
        guard let url = Self.bundleURL(of: app) else { throw .refused(.appNotFound) }
        let useShadow = (shadow?.canHost == true) && wouldOpenInFront(app)
        let previousFront = NSWorkspace.shared.frontmostApplication
        if useShadow, let shadow {
            _ = await shadow.ensureActive()
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.hides = useShadow
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false
        if Self.embedsChromium(url) {
            configuration.arguments = ["--force-renderer-accessibility"]
        }
        let running: NSRunningApplication
        do {
            running = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        } catch {
            Log.engine.error("Could not open an app: \(String(describing: error), privacy: .public)")
            throw .refused(.appNotFound)
        }

        if useShadow, let shadow {
            await shadow.hostLaunchedApp(running, previousFront: previousFront, front: front)
        } else {
            front.opened(running.processIdentifier) { [weak self] in self?.learn(app) }
        }
        return App(
            pid: running.processIdentifier, name: running.localizedName ?? app.name,
            bundleID: running.bundleIdentifier ?? app.bundleID, path: url.path(percentEncoded: false))
    }

    /// `app` came to the front by itself after Front Desk opened it: never open it again.
    private func learn(_ app: App) {
        learned.insert(Self.key(app))
        save()
        Log.ui.error("An app Front Desk opened came to the front by itself; Front Desk will not open it again")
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
