// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import Darwin

/// Read the approval on the exact bundle LaunchServices would open. A running app has
/// already made it past first open and never reaches this check.
enum FirstOpen {
    @MainActor
    static func unapprovedPath(_ app: App) -> String? {
        guard let url = AppOpening.bundleURL(of: app) else { return nil }
        let needsApproval =
            quarantineNeedsApproval(at: url)
            ?? Bundle(url: url)?.executableURL.flatMap(quarantineNeedsApproval(at:))
        return needsApproval == true ? url.path(percentEncoded: false) : nil
    }

    private static func quarantineNeedsApproval(at url: URL) -> Bool? {
        let path = url.path(percentEncoded: false)
        let attribute = "com.apple.quarantine"
        let length = getxattr(path, attribute, nil, 0, 0, 0)
        guard length >= 0 else { return errno == ENOATTR || errno == ENOENT ? nil : true }
        // Only the flag field before the first semicolon matters. Bound the read in case
        // the metadata is malformed. Neither the event ID nor the download source is needed.
        guard length > 0, length <= 1024 else { return true }
        var bytes = [UInt8](repeating: 0, count: length)
        let read = getxattr(path, attribute, &bytes, bytes.count, 0, 0)
        guard read >= 0 else { return errno == ENOATTR || errno == ENOENT ? nil : true }
        return needsApproval(quarantine: String(decoding: bytes.prefix(read), as: UTF8.self))
    }

    static func needsApproval(quarantine: String) -> Bool {
        guard let field = quarantine.split(separator: ";", omittingEmptySubsequences: false).first,
            let flags = UInt16(field, radix: 16)
        else { return true }
        // The system keeps the attribute after first open and sets its user-approved bit.
        let userApproved: UInt16 = 0x0040
        return flags & userApproved == 0
    }
}
