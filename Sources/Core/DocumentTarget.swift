// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
public import Wire

/// An existing Preview document. Even a nonactivating launch can take focus.
public struct DocumentTarget: Sendable {
    public let path: String
    public static let viewer = App(
        pid: App.notRunning, name: "Preview", bundleID: "com.apple.Preview",
        path: "/System/Applications/Preview.app")

    public init?(_ name: String) {
        guard name.hasPrefix("/"), name.lowercased().hasSuffix(".pdf") else { return nil }
        path = name
    }

    public static let unconfirmed = Problem(
        .windowNotFound,
        detail:
            "Could not identify one open Preview window for this PDF. Attach it with the pdf argument to js to work on its saved contents."
    )
}
