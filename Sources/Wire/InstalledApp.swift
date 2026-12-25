// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Foundation

/// The app needs a stable path for macOS privacy grants. Use the actual executable's
/// enclosing bundle on both sides of the socket.
public enum InstalledApp {
    public static let moveInstruction = "Drag this app to Applications, then open that copy in Finder."

    public static func isAllowed(_ bundle: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let path = carrier(of: bundle.resolvingSymlinksInPath().standardizedFileURL)
        guard !path.pathComponents.contains("AppTranslocation") else { return false }
        let folder = path.deletingLastPathComponent().path
        return [URL(filePath: "/Applications"), home.appending(path: "Applications")]
            .map { $0.resolvingSymlinksInPath().standardizedFileURL.path }
            .contains(folder)
    }

    /// The app the person installed: the one carrying this bundle in its `Contents/Helpers`, or this
    /// bundle itself.
    public static func carrier(of bundle: URL) -> URL {
        let helpers = bundle.deletingLastPathComponent()
        let app = helpers.deletingLastPathComponent().deletingLastPathComponent()
        return app.pathExtension == "app" && helpers.path == app.appending(path: "Contents/Helpers").path
            ? app : bundle
    }

    /// Whether another app carries this one. That app then walks the person through the switches and
    /// tells their agents about it, so this one does neither.
    public static func isCarried(_ bundle: URL) -> Bool {
        let bundle = bundle.resolvingSymlinksInPath().standardizedFileURL
        return carrier(of: bundle) != bundle
    }
}
