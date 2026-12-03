// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Foundation

/// Where the host keeps its files. Every folder is named by bundle ID, so the development build
/// and the release build never share a socket or a marker. The CLI and the host derive the same
/// paths from the same bundle ID.
public struct HostPaths: Sendable, Equatable {
    public let bundleID: String
    public let supportDirectory: URL

    public init(bundleID: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.bundleID = bundleID
        supportDirectory = home.appending(path: "Library/Application Support/\(bundleID)", directoryHint: .isDirectory)
    }

    /// The host's listening socket, `0600` inside a `0700` folder.
    public var socket: URL { Self.socket(in: supportDirectory) }

    public static func socket(in supportDirectory: URL) -> URL { supportDirectory.appending(path: "host.sock") }

    /// The host's browser bridge socket, `0600` inside the same `0700` folder.
    public var browserSocket: URL { Self.browserSocket(in: supportDirectory) }

    public static func browserSocket(in supportDirectory: URL) -> URL {
        supportDirectory.appending(path: "browser.sock")
    }

    /// Held with `flock` by the running host, so a second copy exits instead of taking the socket.
    public var lock: URL { supportDirectory.appending(path: "host.lock") }

    /// Present while the user has quit Front Desk. The CLI never starts the host while it exists.
    public var quitMarker: URL { supportDirectory.appending(path: "quit") }

    /// Present from when Sparkle begins restarting Front Desk until the new socket is ready.
    public var updatingMarker: URL { supportDirectory.appending(path: "updating") }

    /// The agents the user stopped, so a Stop outlives a host restart.
    public var stopMarks: URL { supportDirectory.appending(path: "stops.json") }

    /// The next element ID of each recent conversation, so IDs never repeat across a restart.
    public var elementIDs: URL { supportDirectory.appending(path: "element-ids.json") }

    /// The apps Front Desk saw come to the front by themselves after it opened them, so it never
    /// opens them again.
    public var opensInFront: URL { supportDirectory.appending(path: "opens-in-front.json") }

    /// The process ID and path of the current reading-and-input child, so a leftover one can be
    /// ended at the next launch.
    public var enginePIDFile: URL { supportDirectory.appending(path: "engine.pid") }

    /// The child's home, so nothing it writes lands in the user's home folder.
    public var engineHome: URL { supportDirectory.appending(path: "engine", directoryHint: .isDirectory) }

    /// The user's own Applications folder. The reading-and-input child lists the apps in it as
    /// installed, through a link in its home.
    public var userApplications: URL {
        supportDirectory.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Applications", directoryHint: .isDirectory)
    }

    /// Screenshots and saved trees, one folder per session. Disposable.
    public var sessionCaches: URL {
        supportDirectory.deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Caches/\(bundleID)/sessions", directoryHint: .isDirectory)
    }

    /// `sun_path` holds 104 bytes including the terminating NUL; a longer path would be truncated
    /// silently by `bind` and `connect`.
    public static let maximumSocketPathBytes = 103

    public var socketPathFits: Bool {
        socket.path(percentEncoded: false).utf8.count <= Self.maximumSocketPathBytes
    }
}
