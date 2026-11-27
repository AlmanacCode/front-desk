// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
import Foundation
import Wire

/// Holds `flock` on the host's lock file for the life of the process. Whoever holds it owns the
/// socket path, so a second copy (a development build launched twice, say) can never unlink the
/// first one's socket. The kernel drops the lock when the process exits, however it exits.
struct SingleInstance: Sendable {
    private let descriptor: Int32

    enum Failure: Error {
        case alreadyRunning
        case cannotOpen(path: String, errno: Int32)
    }

    init(paths: HostPaths) throws {
        try Self.prepare(paths.supportDirectory)
        let path = paths.lock.path(percentEncoded: false)
        let descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw Failure.cannotOpen(path: path, errno: errno) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            throw Failure.alreadyRunning
        }
        self.descriptor = descriptor
    }

    /// The support folder holds the socket, so only this user may enter it.
    private static func prepare(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700], ofItemAtPath: directory.path(percentEncoded: false))
    }
}
