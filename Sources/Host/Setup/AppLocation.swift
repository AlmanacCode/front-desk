// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import Darwin

/// Keeps the app in Applications. macOS ties both switches, and macOS 15's screen question, to
/// where the app lives: run from Downloads or a disk image, it looks like another app, and every
/// grant would be asked again after the user tidies up. So before any switch is asked for, the
/// app copies itself into Applications and reopens from there.
enum AppLocation {
    /// Whether the app sits directly in /Applications or ~/Applications.
    static func isInstalled(_ bundle: URL) -> Bool {
        let folder = bundle.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [URL(filePath: "/Applications"), home.appending(path: "Applications")]
            .map(\.standardizedFileURL.path)
            .contains(folder.path)
    }

    /// Whether the running app sits outside Applications and should move before anything else.
    static func needsMove() -> Bool {
        !isInstalled(original(Bundle.main.bundleURL))
    }

    /// Copies the running app into Applications, reopens the copy and quits. Returns false, and
    /// changes nothing, when the copy fails; the app then carries on from where it is.
    @MainActor
    static func move() -> Bool {
        let running = original(Bundle.main.bundleURL)
        let destination = URL(filePath: "/Applications", directoryHint: .isDirectory)
            .appending(path: running.lastPathComponent)
        do {
            if FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) {
                try FileManager.default.trashItem(at: destination, resultingItemURL: nil)
            }
            try FileManager.default.copyItem(at: running, to: destination)
            try allowWhereItIs(destination)
        } catch {
            Log.setup.error("Could not copy the app into Applications: \(error, privacy: .public)")
            return false
        }
        Log.setup.notice("Moved into Applications from \(running.path(percentEncoded: false), privacy: .public)")
        removeOriginal(running)
        // No resume argument: the copy opens as the user's own open of the app, which it is.
        Relaunch.now(destination, arguments: [])
        return true
    }

    /// macOS already checked this app before it ran. Without the download mark, the copy opens
    /// from Applications itself, not from another random read-only path.
    private static func allowWhereItIs(_ bundle: URL) throws {
        let xattr = Process()
        xattr.executableURL = URL(filePath: "/usr/bin/xattr")
        xattr.arguments = ["-dr", "com.apple.quarantine", bundle.path(percentEncoded: false)]
        try xattr.run()
        xattr.waitUntilExit()
    }

    /// Leaves a disk image alone; anywhere else, the old copy goes to the Bin so only one remains.
    private static func removeOriginal(_ bundle: URL) {
        do {
            let volume = try bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey])
            guard volume.volumeIsReadOnly != true else { return }
            try FileManager.default.trashItem(at: bundle, resultingItemURL: nil)
        } catch {
            Log.setup.notice("Left the original copy in place: \(error, privacy: .public)")
        }
    }

    /// Where the user put the app. An app opened from Downloads straight after download runs from
    /// a random read-only path (App Translocation); macOS says where the real copy is through a
    /// function it exports but does not declare in a public header.
    private static func original(_ bundle: URL) -> URL {
        guard bundle.path(percentEncoded: false).contains("/AppTranslocation/"),
            let security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
            let symbol = dlsym(security, "SecTranslocateCreateOriginalPathForURL")
        else { return bundle }
        typealias Original = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        let function = unsafeBitCast(symbol, to: Original.self)
        guard let url = function(bundle as CFURL, nil)?.takeRetainedValue() else { return bundle }
        return url as URL
    }
}
