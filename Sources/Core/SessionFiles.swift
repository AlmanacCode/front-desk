// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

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
        let file = newFile(stem, extension: "txt")
        do {
            try prepare()
            try Data(text.utf8).write(to: file, options: .atomic)
            return file.path(percentEncoded: false)
        } catch {
            Log.sessions.error("Could not save a session file: \(error, privacy: .public)")
            return nil
        }
    }

    /// The capture process does not report a typed write error. Only consult the volume after
    /// capture fails, using the largest the screenshot can be even without JPEG compression.
    var tooFullForScreenshot: Bool {
        do {
            let capacity = try folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
            return capacity.map { $0 < Limits.screenshotLongestSide * Limits.screenshotShortestSide * 4 } == true
        } catch {
            return false
        }
    }

    public func prepare() throws {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}
