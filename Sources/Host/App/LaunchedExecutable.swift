// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
import Foundation

/// The file this process was started from. An app that carries this one updates both at once by
/// swapping its bundle, and nothing tells the running host: a new file at the same path does.
struct LaunchedExecutable {
    private let url: URL
    private let inode: ino_t?

    init(_ url: URL) {
        self.url = url
        inode = Self.inode(of: url)
    }

    /// False while the file is missing: a swap is half done, and there is nothing to restart into.
    var isReplaced: Bool {
        guard let inode, let current = Self.inode(of: url) else { return false }
        return current != inode
    }

    private static func inode(of url: URL) -> ino_t? {
        var info = stat()
        return stat(url.path(percentEncoded: false), &info) == 0 ? info.st_ino : nil
    }
}
