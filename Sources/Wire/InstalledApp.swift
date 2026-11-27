// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Foundation

/// The app needs a stable path for macOS privacy grants. Use the actual executable's
/// enclosing bundle on both sides of the socket.
public enum InstalledApp {
    public static let moveInstruction = "Drag this app to Applications, then open that copy in Finder."

    public static func isAllowed(_ bundle: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let path = bundle.resolvingSymlinksInPath().standardizedFileURL
        guard !path.pathComponents.contains("AppTranslocation") else { return false }
        let folder = path.deletingLastPathComponent().path
        return [URL(filePath: "/Applications"), home.appending(path: "Applications")]
            .map { $0.resolvingSymlinksInPath().standardizedFileURL.path }
            .contains(folder)
    }
}
