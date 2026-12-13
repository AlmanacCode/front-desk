// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
import Wire

/// Preflight the entire selection before any step runs. An empty list can
/// leave an older attachment selected even though Chrome reports success.
enum BrowserUpload {
    enum Availability: String {
        case update = "update-extension"
        case permission = "enable-file-urls"
        case ready

        init(verified: Bool, fileAccess: Bool) {
            self = verified ? (fileAccess ? .ready : .permission) : .update
        }

        var description: String {
            switch self {
            case .update: "update the extension for uploads"
            case .permission: "allow file URLs for uploads"
            case .ready: "uploads ready"
            }
        }
    }

    static let unsupported = BrowserReply(
        output: "",
        problem: Problem(
            .versionMismatch,
            detail: "This profile’s Front Desk extension cannot verify attachments. No upload was started."))

    static let invalid = Problem(
        .invalidCommand, detail: "Use file or files with one or more absolute paths to readable files.")

    static func validate(_ paths: [String]) throws(Problem) {
        guard !paths.isEmpty else { throw invalid }
        for path in paths {
            var info = stat()
            guard path.hasPrefix("/"), !path.utf8.contains(0),
                stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, access(path, R_OK) == 0
            else { throw invalid }
        }
    }

    private static let invalidReceipt = Problem(
        .invalidCommand, detail: "Use a success phrase for receipt, or an object with css and prefix.")

    private static func validText(_ text: String, limit: Int) -> Bool {
        text.utf8.count <= limit && !text.allSatisfy(\.isWhitespace) && !text.utf8.contains(0)
    }

    static func normalize(_ step: inout [String: JSONValue], downloads: [BrowserDownload] = []) throws(Problem) {
        let paths: [String]
        switch (step["file"], step["files"]) {
        case (.string(let path), nil), (nil, .string(let path)):
            paths = [path]
        case (nil, .array(let values)):
            paths = values.compactMap(\.stringValue)
            guard paths.count == values.count else { throw invalid }
        default: throw invalid
        }
        if let receipt = step["receipt"] {
            let prefix: String
            switch receipt {
            case .string(let text): prefix = text
            case .object(let spec):
                guard spec.count == 2, let css = spec["css"]?.stringValue, validText(css, limit: 512),
                    let text = spec["prefix"]?.stringValue
                else { throw invalidReceipt }
                prefix = text
            default: throw invalidReceipt
            }
            guard validText(prefix, limit: 256) else { throw invalidReceipt }
            if let timeout = step["timeoutMs"] {
                guard let ms = timeout.numberValue, let value = Int(exactly: ms), (1...50000).contains(value) else {
                    throw Problem(.invalidCommand, detail: "Choose a receipt timeout from 1 to 50000 milliseconds.")
                }
            }
        }
        let resolved = try resolve(paths, downloads: downloads)
        step.removeValue(forKey: "file")
        step["files"] = .array(resolved.map(JSONValue.string))
    }

    static func resolve(_ paths: [String], downloads: [BrowserDownload]) throws(Problem) -> [String] {
        var resolved: [String] = []
        for file in paths { resolved.append(try BrowserDownload.resolve(file, in: downloads)) }
        try validate(resolved)
        return resolved
    }
}

extension BrowserProfileInfo {
    var uploads: BrowserUpload.Availability {
        .init(verified: verifiedUploads, fileAccess: fileAccessAllowed)
    }
}
