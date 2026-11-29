// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// An app on this Mac, running or not. One session at a time holds a running app, through
/// `Sessions`.
public struct App: Sendable, Hashable {
    /// `notRunning` when the app is not running.
    public let pid: Int32

    public static let notRunning: Int32 = 0
    /// The name the user knows it by ("Mail"), for output, the menu and Problem details.
    public let name: String
    public let bundleID: String?
    /// The `.app` bundle, when known.
    public let path: String?

    public init(pid: Int32, name: String, bundleID: String? = nil, path: String? = nil) {
        self.pid = pid
        // An invisible mark in the name only ever stops an agent from typing it back.
        self.name = DisplayName.visible(name)
        self.bundleID = bundleID
        self.path = path
    }

    var isGoogleChrome: Bool {
        ["com.google.chrome", "com.google.chrome.for.testing"].contains(bundleID?.lowercased())
    }

    public var isRunning: Bool { pid > 0 }
}
