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

    /// A name picks an app family. A PID picks a process. A title picks a running window.
    /// An installed app opens behind the person's app, unless it would come forward.
    public func app(
        named name: String, deadline: Deadline, canRead: @Sendable (App) async -> Bool = { _ in true },
        vet: @Sendable (App) async throws -> Void
    ) async throws -> (app: App, launched: Bool, window: Window?, byTitle: Bool) {
        let running = await mac.runningApps()
        let pid = Int32(name.hasPrefix("pid:") ? String(name.dropFirst(4)) : name)
        if let pid, pid > 0 {
            let listed =
                if let app = running.first(where: { $0.pid == pid }) { [app] } else {
                    try await engine.apps(deadline: deadline).filter { $0.pid == pid }
                }
            guard let app = listed.first else { throw CallError.appNotFound(name: name) }
            try await vet(app)
            return (app, false, nil, false)
        }
        if let target = DocumentTarget(name) {
            let viewer = DocumentTarget.viewer
            try await vet(viewer)
            let candidates = running.filter { $0.bundleID == viewer.bundleID }
            guard candidates.count == 1, let app = candidates.first, let path = app.path,
                URL(filePath: path, directoryHint: .isDirectory).path == viewer.path
            else {
                throw DocumentTarget.unconfirmed
            }
            try await vet(app)
            guard let window = try await mac.documentWindow(app.pid, target.path), window.pid == app.pid else {
                throw DocumentTarget.unconfirmed
            }
            return (app, false, window, true)
        }
        if name.hasPrefix("/") {
            let path = URL(filePath: name).resolvingSymlinksInPath().standardizedFileURL
            guard let bundleName = DisplayName.bundleName(ofPath: path.path),
                let bundle = Bundle(url: path), let id = bundle.bundleIdentifier,
                let executable = bundle.executableURL, FileManager.default.isExecutableFile(atPath: executable.path)
            else { throw CallError.appPathNotFound(name) }
            let app =
                running.first {
                    guard let runningPath = $0.path else { return false }
                    return URL(filePath: runningPath).resolvingSymlinksInPath().standardizedFileURL.path == path.path
                }
                ?? App(
                    pid: App.notRunning,
                    name: bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                        ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String ?? bundleName,
                    bundleID: id, path: path.path)
            try await vet(app)
            return try await open(app)
        }
        var candidates = matches(name, among: running, checkBundleName: false)
        if candidates.count == 1, let app = candidates.first {
            try await vet(app)
            if let window = try await frontWindow(of: app, deadline: deadline) {
                return (app, false, window, false)
            }
        }
        let catalog = try await catalog(running: running, deadline: deadline)
        candidates = matches(name, among: catalog, checkBundleName: true)
        if let first = candidates.first {
            guard candidates.dropFirst().allSatisfy({ same(first, $0) }) else {
                let choices = Set(candidates.map { $0.bundleID ?? $0.path ?? $0.name }).sorted()
                throw CallError.appAmbiguous(name: name, choices: choices)
            }
            try await vet(first)
            if !first.isRunning { return try await open(first) }
            if candidates.count > 1 {
                for app in candidates {
                    try await vet(app)
                    do {
                        if let window = try await frontWindow(of: app, deadline: deadline) {
                            return (app, false, window, false)
                        }
                    } catch EngineError.refused(.appGone) {
                        continue
                    }
                }
            }
            return (first, false, nil, false)
        }

        let windows = try await titledWindows(
            in: catalog.filter(\.isRunning), exactTitle: name, deadline: deadline, canRead: canRead)
        let matches = Self.titleMatches(name, in: windows.map(\.window))
        guard let window = matches.first else { throw CallError.appNotFound(name: name) }
        guard matches.count == 1, let app = catalog.first(where: { $0.pid == window.pid }) else {
            throw CallError.appAmbiguous(name: name, choices: matches.map { "pid:\($0.pid)" })
        }
        try await vet(app)
        return (app, false, window, true)
    }

    private func open(_ app: App) async throws -> (app: App, launched: Bool, window: Window?, byTitle: Bool) {
        if app.isRunning { return (app, false, nil, false) }
        if let unapprovedPath = await mac.unapprovedLaunchPath(app) {
            throw CallError.appNeedsOpen(
                App(pid: app.pid, name: app.name, bundleID: app.bundleID, path: unapprovedPath))
        }
        if await mac.opensInFront(app) { throw CallError.opensInFront(app: app.name) }
        return (try await mac.launch(app), true, nil, false)
    }

    func catalog(deadline: Deadline) async throws -> [App] {
        try await catalog(running: mac.runningApps(), deadline: deadline)
    }

    private func catalog(running: [App], deadline: Deadline) async throws -> [App] {
        let listed = try await engine.apps(deadline: deadline)
        let runningPIDs = Set(running.map(\.pid))
        let all = running + listed.filter { !runningPIDs.contains($0.pid) }
        var seenPIDs: Set<Int32> = []
        return all.filter { !$0.isRunning || seenPIDs.insert($0.pid).inserted }
    }

    private func matches(_ name: String, among apps: [App], checkBundleName: Bool) -> [App] {
        let wanted = name.lowercased()
        let byPath = apps.filter { $0.path?.lowercased() == wanted || $0.path?.lowercased() == wanted + "/" }
        let byBundle = apps.filter { $0.bundleID?.lowercased() == wanted }
        let key = DisplayName.key(name.hasSuffix(".app") ? String(name.dropLast(4)) : name)
        let byName = apps.filter { DisplayName.key($0.name) == key }
        // The bundle's own name, when the display name is localised or decorated.
        let direct = [byPath, byBundle, byName].first { !$0.isEmpty }
        let candidates =
            direct
            ?? (checkBundleName
                ? apps.filter { app in
                    app.path.flatMap(DisplayName.bundleName(ofPath:)).map(DisplayName.key) == key
                } : [])
        // Drop duplicate installed entries and keep every running instance of an app.
        let running = candidates.filter(\.isRunning).sorted { $0.pid < $1.pid }
        var distinct = running
        for app in candidates where !app.isRunning && !distinct.contains(where: { same($0, app) }) {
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
        if let id = await mac.focusedWindow(app.pid), let focused = windows.shown(id) {
            return focused.window
        }
        return windows.topmost(of: windows.listings)?.window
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
            windows.all.filter { !before.contains($0.window.number) }.compactMap { windows.shown($0.window.number) }
                .map(\.window.number))
        // Only a window on screen: TextEdit lists a hidden "Window" dialog for a moment while it
        // opens a document.
        let shown = windows.listings.filter { opened.contains($0.window.number) && $0.onScreen }
        guard let newest = windows.topmost(of: shown) else {
            return still
        }
        return newest.window
    }

    /// Searches the selected process first and its siblings for the best title match.
    public func window(
        titled title: String, of app: App, deadline: Deadline, acrossProcesses: Bool = true,
        canRead: @Sendable (App) async -> Bool = { _ in true }
    ) async throws -> (app: App, window: Window) {
        let current = try await titledWindows(in: [app], exactTitle: title, deadline: deadline, canRead: canRead)
        let wanted = PrivateText.redact(title)
        if let exact = current.first(where: { PrivateText.redact($0.window.title) == wanted }) {
            return (app, exact.window)
        }
        let siblings =
            if acrossProcesses {
                try await catalog(deadline: deadline)
                    .filter { $0.isRunning && $0.pid != app.pid && same(app, $0) }
                    .sorted { $0.pid < $1.pid }
            } else {
                [App]()
            }
        let family = [app] + siblings
        let listings =
            current + (try await titledWindows(in: siblings, exactTitle: title, deadline: deadline, canRead: canRead))
        let windows = listings.map(\.window)
        guard let match = Self.titleMatches(title, in: windows).first,
            let owner = family.first(where: { $0.pid == match.pid })
        else {
            throw CallError.windowNotFound(app: app.name, title: title, titles: windows.map(\.title))
        }
        return (owner, match)
    }

    private func titledWindows(
        in apps: [App], exactTitle: String, deadline: Deadline, canRead: @Sendable (App) async -> Bool
    ) async throws -> [WindowListing] {
        var listings: [WindowListing] = []
        let wanted = PrivateText.redact(exactTitle)
        for app in apps where await canRead(app) {
            do {
                let windows = try await appWindows(of: app.pid, deadline: deadline)
                let discoverable = windows.listings
                listings += discoverable
                // An explicit title may name a real Accessibility window as small as a strip thumbnail.
                if !wanted.isEmpty, !discoverable.contains(where: { PrivateText.redact($0.window.title) == wanted }) {
                    let exact = windows.all.filter {
                        PrivateText.redact($0.window.title) == wanted && windows.accessible.contains($0.window.number)
                            && windows.owners[$0.window.number] == nil
                    }
                    if exact.count == 1, let exact = exact.first { listings.append(exact) }
                }
            } catch EngineError.refused(.appGone) {
                continue
            }
        }
        return listings
    }

    private static func titleMatches(_ title: String, in windows: [Window]) -> [Window] {
        let wanted = PrivateText.redact(title)
        let named = windows.map { ($0, PrivateText.redact($0.title)) }
        let literal = named.filter { $0.1 == wanted }
        if !literal.isEmpty { return literal.map(\.0) }
        let key = DisplayName.key(wanted)
        let folded = named.filter { DisplayName.key($0.1) == key }
        return (folded.isEmpty ? named.filter { DisplayName.key($0.1).contains(key) } : folded).map(\.0)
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
        let titled = listed.map { listing in
            let window = listing.window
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
            owners: accessible.owners, accessible: accessible.windows, frames: accessible.frames)
    }

    /// An app's listed windows, with what Accessibility says about their sheets.
    struct AppWindows {
        /// Every listed window, sheets included.
        let all: [WindowListing]
        let owners: [Int: Int]
        /// The windows Accessibility lists; empty when it listed none.
        let accessible: Set<Int>
        /// Each window's own frame, where Accessibility gives it.
        var frames: [Int: Rect] = [:]

        /// The windows an agent picks from: the app's own windows, where Accessibility lists them,
        /// not helper windows too small to be one, and not a sheet whose owner is listed: it shows
        /// in that owner. Accessibility leaves out a window on another desktop, so a titled one the
        /// window server lists off screen stays in. A window's size is its own: a narrow window in
        /// Stage Manager's strip (Calculator) is listed at the size of its picture there.
        var listings: [WindowListing] {
            let numbers = Set(all.map(\.window.number))
            return all.filter { listing in
                let number = listing.window.number
                if let owner = owners[number], numbers.contains(owner) { return false }
                if let frame = frames[number] ?? listing.window.frame,
                    frame.width < Limits.windowMinimumWidth || frame.height < Limits.windowMinimumHeight
                {
                    return false
                }
                return accessible.isEmpty || accessible.contains(number)
                    || (!listing.onScreen && !listing.window.title.isEmpty)
            }
        }

        /// The listing that shows `number`: its owner's for a sheet, else its own.
        func shown(_ number: Int) -> WindowListing? {
            let target = owners[number] ?? number
            return listings.first { $0.window.number == target }
        }

        func topmost(of listings: [WindowListing]) -> WindowListing? {
            listings.sorted {
                ($0.onScreen ? 1 : 0, $0.zIndex ?? -1) > ($1.onScreen ? 1 : 0, $1.zIndex ?? -1)
            }.first
        }
    }

    func same(_ a: App, _ b: App) -> Bool {
        if let one = a.bundleID, let other = b.bundleID { return one == other }
        return a.pid == b.pid && a.isRunning || (a.path != nil && a.path == b.path)
    }
}
