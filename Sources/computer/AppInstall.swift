// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
import Foundation

/// The Front Desk app this CLI was installed with. The CLI lives at
/// `<app>/Contents/Helpers/computer` and may be reached through a symlink on `PATH`, so the app is
/// found from the real executable path, and the CLI always talks to the host it shipped with.
struct AppInstall: Equatable {
    let bundle: URL
    let bundleID: String

    static func enclosingThisExecutable() -> AppInstall? {
        var size: UInt32 = 0
        _NSGetExecutablePath(nil, &size)
        var buffer = [CChar](repeating: 0, count: Int(size))
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
        let executable = URL(filePath: String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self))
        return enclosing(executable.resolvingSymlinksInPath())
    }

    /// The app three levels up from `Contents/Helpers/computer`, if there is one.
    static func enclosing(_ executable: URL) -> AppInstall? {
        let bundle = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard bundle.pathExtension == "app", let bundleID = Bundle(url: bundle)?.bundleIdentifier else { return nil }
        return AppInstall(bundle: bundle, bundleID: bundleID)
    }
}
