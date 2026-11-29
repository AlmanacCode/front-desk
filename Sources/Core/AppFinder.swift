// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
public import Wire

/// Finds the app an agent names and the window it means.
public struct AppFinder: Sendable {
    let engine: any Engine
    let mac: MacAccess

    public init(engine: any Engine, mac: MacAccess) {
        self.engine = engine
        self.mac = mac
    }

    /// The app named by display name, bundle ID or `.app` path, opened behind the person's app if it
    /// is not running, and whether this call opened it. `vet` sees the app first and may refuse it,
    /// before anything opens it. An app that brings itself to the front when it opens is not opened:
    /// the person opens it.
    public func app(
        named name: String, deadline: Deadline, vet: @Sendable (App) async throws -> Void
    ) async throws -> (app: App, launched: Bool) {
        let running = matches(name, among: await mac.runningApps(), checkBundleName: false)
        if running.count == 1, let match = running.first {
            try await vet(match)
            return (match, false)
        }
        let apps = try await engine.apps(deadline: deadline)
        let distinct = matches(name, among: apps, checkBundleName: true)
        guard let first = distinct.first else { throw CallError.appNotFound(name: name) }
        guard distinct.count == 1 else {
            throw CallError.appAmbiguous(name: name, choices: distinct.map { $0.bundleID ?? $0.path ?? $0.name })
        }
        try await vet(first)
        if first.isRunning { return (first, false) }
        if await mac.opensInFront(first) { throw CallError.opensInFront(app: first.name) }
        return (try await mac.launch(first), true)
    }

    private func matches(_ name: String, among apps: [App], checkBundleName: Bool) -> [App] {
        let wanted = name.lowercased()
        let wantedWithSlash = wanted + "/"
        var candidates = apps.filter {
            guard let path = $0.path?.lowercased() else { return false }
            return path == wanted || path == wantedWithSlash
        }
        if candidates.isEmpty, name.hasPrefix("/") {
            // The per-user catalog lists bundles through a link to the user's Applications folder.
            // Only resolve paths with the requested bundle name; opening every bundle is expensive.
            let requested = URL(fileURLWithPath: name)
            let basename = requested.lastPathComponent.lowercased()
            let resolved = requested.resolvingSymlinksInPath().path.lowercased()
            candidates = apps.filter { app in
                guard let path = app.path else { return false }
                let bundle = URL(fileURLWithPath: path)
                return bundle.lastPathComponent.lowercased() == basename
                    && bundle.resolvingSymlinksInPath().path.lowercased() == resolved
            }
            if candidates.isEmpty { return [] }
        }
        if candidates.isEmpty { candidates = apps.filter { $0.bundleID?.lowercased() == wanted } }
        if candidates.isEmpty {
            let key = DisplayName.key(name.hasSuffix(".app") ? String(name.dropLast(4)) : name)
            candidates = apps.filter { DisplayName.key($0.name) == key }
            // Only consult the bundles on disk when all in-memory matches missed.
            if candidates.isEmpty && checkBundleName {
                candidates = apps.filter { app in
                    app.path.flatMap(DisplayName.bundleName(ofPath:)).map(DisplayName.key) == key
                }
            }
        }
        // One app can be listed twice, once running and once installed.
        var distinct: [App] = []
        for app in candidates.sorted(by: { $0.isRunning && !$1.isRunning })
        where !distinct.contains(where: { same($0, app) }) {
            distinct.append(app)
        }
        return distinct
    }

    /// The window the app has in front: its focused window when the host can read it, else the
    /// highest on screen. A sheet in front stands for the window it is attached to. Nil when the
    /// app has no window open, which is a state of its own, not a failure.
    public func frontWindow(of app: App, deadline: Deadline) async throws -> Window? {
        try await frontWindow(of: app, in: appWindows(of: app.pid, deadline: deadline))
    }

    private func frontWindow(of app: App, in windows: AppWindows) async -> Window? {
        let listings = windows.listings
        guard listings.count > 1 else { return listings.first?.window }
        if let id = await mac.focusedWindow(app.pid),
            let focused = listings.first(where: { $0.window.number == (windows.owners[id] ?? id) })
        {
            return focused.window
        }
        return windows.topmost(of: listings)?.window
    }

    /// The window to show after an action in `current`. An action that opened a window on screen
    /// (a new document, a dialog) shows that window; one that opened a sheet shows the sheet's window,
    /// whose tree holds the sheet; otherwise it stays on `current`, wherever the app's focus is.
    /// An app in the background keeps its focus where it was, so its focus says nothing about
    /// where the agent acted. When `current` closed, or there was none, the app's front window is
    /// shown, and nil when the app has no window open.
    ///
    /// - Parameter before: the app's window numbers just before the call's first action in it.
    public func window(
        after current: Window?, opened before: Set<Int>?, of app: App, deadline: Deadline
    ) async throws -> Window? {
        let windows = try await appWindows(of: app.pid, deadline: deadline)
        guard let current else { return await frontWindow(of: app, in: windows) }
        // Selection filters apply to discovery only. A tab, full-screen transition or
        // strip thumbnail can remove the exact ID from the discoverable list.
        guard let still = windows.all.first(where: { $0.window == current })?.window else {
            if mac.windowExists(current) != false { return current }
            return await frontWindow(of: app, in: windows)
        }
        guard let before else { return still }
        let opened = Set(
            windows.all.lazy.map(\.window.number).filter { !before.contains($0) }.map {
                windows.owners[$0] ?? $0
            })
        // Only a window on screen: TextEdit lists a hidden "Window" dialog for a moment while it
        // opens a document.
        let shown = windows.listings.filter { opened.contains($0.window.number) && $0.onScreen }
        guard let newest = windows.topmost(of: shown) else {
            return still
        }
        return newest.window
    }

    /// A window of the app by title: exact, then ignoring case, then containing the words.
    public func window(titled title: String, of app: App, deadline: Deadline) async throws -> Window {
        let listings = try await windows(of: app.pid, deadline: deadline)
        let key = DisplayName.key(title)
        let match =
            listings.first { $0.window.title == title }
            ?? listings.first { DisplayName.key($0.window.title) == key }
            ?? listings.first { DisplayName.key($0.window.title).contains(key) }
        guard let match else {
            throw CallError.windowNotFound(app: app.name, title: title, titles: listings.map(\.window.title))
        }
        return match.window
    }

    /// The app's windows with their titles, sheets left out: each is part of its owner's tree.
    public func windows(of pid: Int32, deadline: Deadline) async throws -> [WindowListing] {
        try await appWindows(of: pid, deadline: deadline).listings
    }

    /// The window numbers the app has now, sheets included, to tell later which ones an action
    /// opened.
    public func windowNumbers(of pid: Int32, deadline: Deadline) async throws -> Set<Int> {
        Set(try await engine.windows(of: pid, deadline: deadline).map(\.window.number))
    }

    /// Accessibility knows an exact window's current title even while WindowServer's list is
    /// incomplete or behind a tab change.
    func appWindows(of pid: Int32, deadline: Deadline) async throws -> AppWindows {
        async let accessibility = mac.windows(pid)
        let listed = try await engine.windows(of: pid, deadline: deadline)
        let accessible = await accessibility
        let titled = listed.compactMap { listing -> WindowListing? in
            let window = listing.window
            guard !accessible.inputOverlays.contains(window.number) else { return nil }
            guard let title = accessible.titles[window.number], title != window.title else { return listing }
            return WindowListing(
                window: Window(pid: window.pid, number: window.number, title: title, frame: window.frame),
                zIndex: listing.zIndex, onScreen: listing.onScreen)
        }
        let listedIDs = Set(titled.map(\.window.number))
        let omitted = accessible.titles.compactMap { number, title -> WindowListing? in
            guard !listedIDs.contains(number) else { return nil }
            let window = Window(pid: pid, number: number, title: title)
            guard mac.windowExists(window) == true else { return nil }
            return WindowListing(window: window, zIndex: nil, onScreen: false)
        }
        return AppWindows(
            all: titled + omitted.sorted { $0.window.number < $1.window.number },
            owners: accessible.owners, accessible: accessible.windows)
    }

    /// An app's listed windows, with what Accessibility says about their sheets.
    struct AppWindows {
        /// Every listed window, sheets included.
        let all: [WindowListing]
        let owners: [Int: Int]
        /// The windows Accessibility lists; empty when it listed none.
        let accessible: Set<Int>

        /// The windows an agent picks from: the app's own windows, where Accessibility lists them,
        /// not helper windows too small to be one, and not a sheet whose owner is listed: it shows
        /// in that owner. Accessibility leaves out a window on another desktop, so a titled one the
        /// window server lists off screen stays in.
        var listings: [WindowListing] {
            let numbers = Set(all.map(\.window.number))
            return all.filter { listing in
                let number = listing.window.number
                if let owner = owners[number], numbers.contains(owner) { return false }
                if let frame = listing.window.frame,
                    frame.width < Limits.windowMinimumWidth || frame.height < Limits.windowMinimumHeight
                {
                    return false
                }
                return accessible.isEmpty || accessible.contains(number)
                    || (!listing.onScreen && !listing.window.title.isEmpty)
            }
        }

        func topmost(of listings: [WindowListing]) -> WindowListing? {
            listings.sorted {
                ($0.onScreen ? 1 : 0, $0.zIndex ?? -1) > ($1.onScreen ? 1 : 0, $1.zIndex ?? -1)
            }.first
        }
    }

    private func same(_ a: App, _ b: App) -> Bool {
        if let one = a.bundleID, let other = b.bundleID { return one == other }
        return a.path != nil && a.path == b.path
    }
}
