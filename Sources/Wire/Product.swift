// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Foundation

/// What people and agents call this app: the name macOS shows for it in its menus and switches. The
/// same code ships as Front Desk and, carried inside another app, under that app's name.
public enum Product {
    public static let name = name(around: Bundle.main.executableURL)

    /// The name of the app whose `Contents/MacOS` or `Contents/Helpers` holds the executable, which
    /// may be reached through a link on `PATH`. "Front Desk" outside an app.
    public static func name(around executable: URL?) -> String {
        guard let executable else { return "Front Desk" }
        let app = executable.resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard app.pathExtension == "app" else { return "Front Desk" }
        return Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Front Desk"
    }
}
