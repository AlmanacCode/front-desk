// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import Wire

extension AppReader {
    /// AXDocument identifies the file even with hidden extensions, localized
    /// page counters, or two documents with the same basename.
    static func documentWindow(_ pid: Int32, path: String) async throws -> Window? {
        let result: Result<Window?, Problem> = await onQueue {
            let wanted = URL(filePath: path).resolvingSymlinksInPath().standardizedFileURL
            let read = Read()
            guard let windows: [AXUIElement] = read.attribute(application(pid), kAXWindowsAttribute) else {
                return .failure(DocumentTarget.unconfirmed)
            }
            var match: Window?
            for node in windows {
                guard read.hasTime else { return .failure(DocumentTarget.unconfirmed) }
                guard let raw: String = read.attribute(node, kAXDocumentAttribute),
                    let file = URL(string: raw), file.isFileURL,
                    file.host == nil || file.host == "" || file.host == "localhost",
                    file.resolvingSymlinksInPath().standardizedFileURL.path == wanted.path
                else { continue }
                guard match == nil, let number = read.id(node) else {
                    return .failure(DocumentTarget.unconfirmed)
                }
                let title: String? = read.attribute(node, kAXTitleAttribute)
                match = Window(pid: pid, number: number, title: title)
            }
            return .success(match)
        }
        return try result.get()
    }
}
