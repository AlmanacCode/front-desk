// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Darwin
import Foundation
import Wire

/// Publish a complete copy under one caller-supplied name. The script cannot
/// pick a path. Use the same directory descriptor for staging, rename and cleanup.
struct PDFDestination: Sendable {
    let path: String
    let sessionRoot: URL

    static let invalid = Problem(
        .invalidCommand,
        detail: "Choose a new .pdf name in an existing, writable local folder outside the session cache.")
    static let occupied = Problem(
        .fileExists, detail: "Nothing was replaced. Inspect the existing file before choosing another name.")

    func publish(_ data: Data, beforeSave: @Sendable () async throws -> Void) async throws {
        guard DocumentTarget(path) != nil, !path.utf8.contains(0), !path.contains("//"),
            !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
        else { throw Self.invalid }
        let url = URL(filePath: path, directoryHint: .notDirectory)
        let name = url.lastPathComponent
        guard !name.hasPrefix(".") else { throw Self.invalid }
        let parent = url.deletingLastPathComponent()
        // /tmp and /var are system aliases. Never follow a link selected by the caller.
        let directoryPath = path.hasPrefix("/tmp/") || path.hasPrefix("/var/") ? "/private" + parent.path : parent.path
        let directory = open(directoryPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard directory >= 0 else { throw Self.invalid }
        defer { close(directory) }
        let folder = URL(filePath: directoryPath, directoryHint: .isDirectory)
        do {
            // macOS exposes the same temporary folders through /var and /private/var.
            // Compare the actual directories, including descendants of other sessions.
            var relationship = FileManager.URLRelationship.other
            try FileManager.default.getRelationship(&relationship, ofDirectoryAt: sessionRoot, toItemAt: folder)
            guard relationship == .other else { throw Self.invalid }
            let values = try folder.resourceValues(forKeys: [.volumeIsLocalKey, .isUbiquitousItemKey])
            guard values.volumeIsLocal == true, values.isUbiquitousItem != true else { throw Self.invalid }
        } catch { throw Self.invalid }

        let stage = ".front-desk-\(UUID().uuidString).tmp"
        let fd = openat(directory, stage, O_CREAT | O_WRONLY | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Self.failure(errno) }
        var published = false
        defer {
            if !published, unlinkat(directory, stage, 0) != 0, errno != ENOENT {
                Log.sessions.error("Could not remove an unpublished PDF staging file")
            }
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try file.write(contentsOf: data)
            try file.synchronize()
            try file.close()
        } catch let error as CocoaError where error.code == .fileWriteOutOfSpace {
            throw Self.failure(ENOSPC)
        } catch { throw Self.invalid }

        try await beforeSave()
        // A folder could have moved while the copy was being written. Do not
        // publish to the old location and report a path that now means another folder.
        let current = open(directoryPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard current >= 0 else { throw Self.invalid }
        defer { close(current) }
        var original = stat()
        var checked = stat()
        guard fstat(directory, &original) == 0, fstat(current, &checked) == 0,
            original.st_dev == checked.st_dev, original.st_ino == checked.st_ino
        else { throw Self.invalid }
        // Atomic even when two sessions request the same destination at once.
        guard renameatx_np(directory, stage, directory, name, UInt32(RENAME_EXCL)) == 0 else {
            let code = errno
            if code == EEXIST { throw Self.occupied }
            throw Self.failure(code)
        }
        published = true
    }

    private static func failure(_ code: Int32) -> Problem {
        if code == ENOSPC || code == EDQUOT {
            return Problem(.diskFull, detail: "Could not save the PDF. Free up disk space.")
        }
        return invalid
    }
}
