// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// Front Desk's Chrome extension, as the host and the CLI know it. Chrome starts the `computer` CLI
/// as the extension's native messaging host and the CLI carries each message to the host
/// unchanged, so the types below are also the JSON the extension reads and writes.
public enum ChromeExtension {
    /// Chrome derives the ID from the public key in the extension's manifest
    /// (`resources/chrome-extension/manifest.json`).
    public static let id = "egpclhhpmoiaajolcbgpifbllcegejhf"
    /// The origin Chrome passes the native messaging host as its one argument.
    public static let origin = "chrome-extension://\(id)/"
    /// The native messaging host's name, which is also its manifest's file name (with `.json`) in
    /// Chrome's `NativeMessagingHosts` folder.
    public static let hostName = "com.usealmanac.frontdesk.chrome"
}

/// The relay's one request. The first carries the extension's hello; each later one carries the
/// answer to the order before it, if there was one. The host answers with the next order, or with
/// none once `Timing` says it has waited long enough, so a relay always has one request open.
public struct BrowserRequest: Sendable, Equatable, Codable {
    public let hello: BrowserHello?
    public let answer: BrowserAnswer?

    public init(hello: BrowserHello? = nil, answer: BrowserAnswer? = nil) {
        self.hello = hello
        self.answer = answer
    }
}

/// The extension's first message on a connection.
public struct BrowserHello: Sendable, Equatable, Codable {
    /// The extension's own version, from its manifest.
    public let version: String

    public init(version: String) {
        self.version = version
    }
}

public struct BrowserReply: Sendable, Equatable, Codable {
    public let order: BrowserOrder?

    public init(order: BrowserOrder?) {
        self.order = order
    }
}

/// What the host asks the extension to do. There is one kind so far.
public struct BrowserOrder: Sendable, Equatable, Codable {
    /// Unique per host run; the answer names it.
    public let id: Int
    public let open: OpenPage

    public init(id: Int, open: OpenPage) {
        self.id = id
        self.open = open
    }
}

/// Open `url` in a new window that does not take the focus, where the bounds say, or where Chrome
/// puts new windows when they are nil.
public struct OpenPage: Sendable, Equatable, Codable {
    public let url: String
    public let left: Int?
    public let top: Int?
    public let width: Int?
    public let height: Int?

    public init(url: String, left: Int? = nil, top: Int? = nil, width: Int? = nil, height: Int? = nil) {
        self.url = url
        self.left = left
        self.top = top
        self.width = width
        self.height = height
    }
}

/// The extension's answer to one order: the window it made, or why it could not.
public struct BrowserAnswer: Sendable, Equatable, Codable {
    public let id: Int
    public let window: BrowserWindow?
    public let error: String?

    public init(id: Int, window: BrowserWindow? = nil, error: String? = nil) {
        self.id = id
        self.window = window
        self.error = error
    }
}

/// A Chrome window, as the extension reads it: Chrome's own window ID and its frame in global screen
/// points, the same coordinates as the window server's.
public struct BrowserWindow: Sendable, Equatable, Codable {
    public let id: Int
    public let left: Int
    public let top: Int
    public let width: Int
    public let height: Int

    public init(id: Int, left: Int, top: Int, width: Int, height: Int) {
        self.id = id
        self.left = left
        self.top = top
        self.width = width
        self.height = height
    }
}
