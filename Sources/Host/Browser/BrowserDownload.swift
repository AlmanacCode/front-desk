// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
import Foundation
import Wire

/// A completed download is a reference to one revision, never a filename search.
/// Retain only metadata. The agent receives no path or signed URL.
struct BrowserDownload {
    let file: String
    private let path: String
    private let revision: Revision

    private struct Revision: Equatable {
        let device: dev_t
        let inode: ino_t
        let bytes: off_t
        let seconds: time_t
        let nanos: Int

        init?(_ path: String) {
            var info = stat()
            guard path.hasPrefix("/"), !path.utf8.contains(0), lstat(path, &info) == 0,
                info.st_mode & S_IFMT == S_IFREG, access(path, R_OK) == 0
            else { return nil }
            device = info.st_dev
            inode = info.st_ino
            bytes = info.st_size
            seconds = info.st_ctimespec.tv_sec
            nanos = info.st_ctimespec.tv_nsec
        }
    }

    init?(guid: String, path: String, bytes: Double, ended: Double) {
        guard UUID(uuidString: guid) != nil, let current = Revision(path),
            Double(current.bytes) == bytes,
            // Chrome timestamps are truncated to milliseconds.
            Double(current.seconds) * 1000 + Double(current.nanos / 1_000_000) <= ended
        else { return nil }
        file = "download:" + guid
        self.path = path
        revision = current
    }

    static func resolve(_ file: String, in downloads: [BrowserDownload]) throws(Problem) -> String {
        guard file.hasPrefix("download:") else { return file }
        guard let match = downloads.first(where: { $0.file == file }), Revision(match.path) == match.revision
        else {
            throw Problem(
                .appChanged,
                detail: "Download unavailable or changed. Read the source tab’s network log. No upload started.")
        }
        return match.path
    }
}

extension BrowserDesk {
    func downloadReceipts(
        _ requests: [JSONValue], files: JSONValue?, profile: String, session: SessionKey
    ) -> [JSONValue] {
        guard let link = links[profile], case .array(let items) = files, !items.isEmpty else { return requests }
        var held = link.downloads[session] ?? []
        let result = requests.map { request -> JSONValue in
            guard case .object(var row) = request, row["method"] == .string("DOWNLOAD"),
                row["state"] == .string("completed"), let guid = row["guid"]?.stringValue,
                let bytes = row["receivedBytes"]?.numberValue,
                let item = items.first(where: { $0["guid"]?.stringValue == guid }),
                let path = item["path"]?.stringValue, let ended = item["ended"]?.numberValue,
                let download = BrowserDownload(guid: guid, path: path, bytes: bytes, ended: ended)
            else { return request }
            held.removeAll { $0.file == download.file }
            held.append(download)
            row["file"] = .string(download.file)
            return .object(row)
        }
        link.downloads[session] = Array(held.suffix(40))
        return result
    }
}
