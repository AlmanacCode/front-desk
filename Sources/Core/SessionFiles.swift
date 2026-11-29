// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import CryptoKit
public import Foundation

/// A session's folder of screenshots, long values and whole trees that did not fit in an output.
/// The host deletes it 30 minutes after the session's last call, and at launch.
public struct SessionFiles: Sendable {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    /// A new file name in the folder, never used before in this session.
    public func newFile(_ stem: String, extension suffix: String) -> URL {
        folder.appending(path: "\(stem)-\(UUID().uuidString.prefix(8).lowercased()).\(suffix)")
    }

    /// Saves `text` and returns its path, or nil when the folder cannot be written, which the
    /// output then says instead of a path.
    public func save(_ text: String, stem: String) -> String? {
        write(Data(text.utf8), to: newFile(stem, extension: "txt"))
    }

    /// A value's path is part of the printed tree and its diff. Keep it stable across reads
    /// and restore the exported bytes if the file was edited or removed.
    func saveValue(_ text: String) -> String? {
        let data = Data(text.utf8)
        let digest = Data(SHA256.hash(data: data)).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-")
            .dropLast()  // A 32-byte digest has one padding character.
        let file = folder.appending(path: "value-\(digest).txt")
        let path = file.path(percentEncoded: false)
        if FileManager.default.fileExists(atPath: path) {
            do {
                let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                if info.isRegularFile == true, info.isSymbolicLink == false, info.fileSize == data.count,
                    try Data(contentsOf: file) == data
                {
                    return path
                }
            } catch {
                // An export can disappear between reads. The atomic write below recreates it.
            }
        }
        return write(data, to: file)
    }

    private func write(_ data: Data, to file: URL) -> String? {
        do {
            try prepare()
            try data.write(to: file, options: .atomic)
            return file.path(percentEncoded: false)
        } catch {
            Log.sessions.error("Could not save a session file: \(error, privacy: .public)")
            return nil
        }
    }

    public func prepare() throws {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}
