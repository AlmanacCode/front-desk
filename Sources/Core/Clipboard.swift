// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import CryptoKit
public import Foundation

/// The person's clipboard, as a call reaches it. Front Desk never writes it for an agent, but an
/// app does when an agent asks it to copy (⌘C, Edit > Copy): that would replace what the person
/// copied. The host fills it from the general pasteboard; tests fill it with fakes.
public struct Clipboard: Sendable {
    /// Moves with every write, by anyone: the one cheap way to tell that the clipboard changed.
    public var count: @Sendable () -> Int
    /// Everything on the clipboard, to put back exactly; nil when it holds more than
    /// `Limits.clipboardKept` or cannot be read.
    public var keep: @Sendable () -> ClipboardContents?
    /// Puts kept contents back, and says whether that worked.
    public var restore: @Sendable (ClipboardContents) -> Bool
    /// The plain text on the clipboard now; nil when it holds no text, or holds a file or a picture
    /// (whose text is only a name).
    public var text: @Sendable () -> String?

    public init(
        count: @escaping @Sendable () -> Int, keep: @escaping @Sendable () -> ClipboardContents?,
        restore: @escaping @Sendable (ClipboardContents) -> Bool, text: @escaping @Sendable () -> String?
    ) {
        self.count = count
        self.keep = keep
        self.restore = restore
        self.text = text
    }

    /// A clipboard nobody writes: for tests and for code that never reaches an app.
    public static let untouched = Clipboard(
        count: { 0 }, keep: { ClipboardContents(items: []) }, restore: { _ in true }, text: { nil })
}

/// What a clipboard held: each item's data by type, as it was written.
public struct ClipboardContents: Sendable, Equatable {
    public let items: [[String: Data]]

    public init(items: [[String: Data]]) {
        self.items = items
    }

    /// Names the contents without keeping them: equal for equal contents, whatever order the types
    /// came in.
    public var digest: String {
        var hash = SHA256()
        for item in items {
            for (type, data) in item.sorted(by: { $0.key < $1.key }) {
                hash.update(data: Data(type.utf8))
                hash.update(data: Data([0]))
                hash.update(data: data)
            }
            hash.update(data: Data([1]))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Text an app copied for an agent, kept apart from the person's clipboard.
public struct AgentCopy: Sendable, Equatable {
    public let text: String
    /// The digest of the person's clipboard as it was put back: the copy stands in for the
    /// clipboard only while it still holds exactly that (once the person copies something new, an
    /// agent asked to paste it must paste theirs). Content, not the change count, which another
    /// process can read late.
    public let personsClipboard: String

    public init(text: String, personsClipboard: String) {
        self.text = text
        self.personsClipboard = personsClipboard
    }
}
