// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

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
}

/// Text an app copied for an agent, kept apart from the person's clipboard.
public struct AgentCopy: Sendable, Equatable {
    public let text: String
    /// The clipboard's count once the person's was put back: the copy stands in for the clipboard
    /// only until the clipboard changes again (the person copies something new, and an agent asked
    /// to paste it must paste theirs).
    public let clipboardCount: Int

    public init(text: String, clipboardCount: Int) {
        self.text = text
        self.clipboardCount = clipboardCount
    }
}
