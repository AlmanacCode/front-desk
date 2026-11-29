// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import UniformTypeIdentifiers

/// The person's clipboard: the general pasteboard every app copies to and pastes from.
enum GeneralPasteboard {
    static let clipboard = Clipboard(
        count: { NSPasteboard.general.changeCount }, keep: keep, restore: restore, text: text)

    /// A copied file or picture also offers its name as text; that is not a text copy.
    private static func text() -> String? {
        let board = NSPasteboard.general
        let things: Set<NSPasteboard.PasteboardType> = [.fileURL, .png, .tiff, .pdf]
        let holdsThings = (board.pasteboardItems ?? []).contains { item in
            item.types.contains { things.contains($0) || UTType($0.rawValue)?.conforms(to: .image) == true }
        }
        return holdsThings ? nil : board.string(forType: .string)
    }

    /// Every item's data by type. Reading a type an app only promised asks that app for it, which is
    /// why this runs only around an input that copies, never on every input.
    private static func keep() -> ClipboardContents? {
        var size = 0
        var items: [[String: Data]] = []
        for item in NSPasteboard.general.pasteboardItems ?? [] {
            var types: [String: Data] = [:]
            for type in item.types {
                guard let data = item.data(forType: type) else { continue }
                size += data.count
                guard size <= Limits.clipboardKept else { return nil }
                types[type.rawValue] = data
            }
            items.append(types)
        }
        return ClipboardContents(items: items)
    }

    private static func restore(_ contents: ClipboardContents) -> Bool {
        let board = NSPasteboard.general
        board.clearContents()
        guard !contents.items.isEmpty else { return true }
        let items = contents.items.map { types in
            let item = NSPasteboardItem()
            for (type, data) in types { item.setData(data, forType: NSPasteboard.PasteboardType(type)) }
            return item
        }
        return board.writeObjects(items)
    }
}
