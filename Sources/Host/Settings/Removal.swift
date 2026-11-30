// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Darwin
import Foundation
import ServiceManagement
import Wire

/// "Remove Front Desk…": takes away everything Front Desk added to this Mac. The files setup
/// recorded writing (the agents' skills, the `computer` link, any folders it made for them), the
/// section it added to Codex's config, its
/// own folders, caches and preferences, its keychain item, its login item and its rows in System
/// Settings; then the app itself goes to the Bin. Only what Front Desk made goes: a folder that
/// now holds something else stays, and so does a `computer` link that points somewhere else.
struct Removal {
    let paths: HostPaths
    /// The running app.
    let bundle: URL
    var home = FileManager.default.homeDirectoryForCurrentUser

    /// What could not be taken away, as paths or plain names, for the log and the confirmation.
    @MainActor
    func run() -> [String] {
        var written = WrittenFiles(file: paths.supportDirectory.appending(path: "written.json")).load()
        // The config is shared. Remove only our sections through CodexConfig.
        written.remove(AgentConnections.codexConfigPath(in: home))
        let command = bundle.appending(path: "Contents/Helpers/computer").path(percentEncoded: false)
        let chromeHost: Data?
        do {
            chromeHost = try ChromeHostManifest(home: home, command: command).contents()
        } catch {
            Log.setup.error("Could not describe the Chrome extension's host file: \(error, privacy: .public)")
            chromeHost = nil
        }
        var left = Self.undo(written, home: home, command: command, skill: bundledSkill(), chromeHost: chromeHost)
        left += CodexConfig(home: home).remove()
        let library = home.appending(path: "Library", directoryHint: .isDirectory)
        let folders = [
            paths.supportDirectory,
            library.appending(path: "Caches/\(paths.bundleID)"),
            library.appending(path: "HTTPStorages/\(paths.bundleID)"),
            library.appending(path: "Saved Application State/\(paths.bundleID).savedState"),
        ]
        for folder in folders { left += Self.remove(folder) }
        UserDefaults.standard.removePersistentDomain(forName: paths.bundleID)
        left += Self.remove(library.appending(path: "Preferences/\(paths.bundleID).plist"))
        if !KeepOutStore.remove(bundleID: paths.bundleID) { left.append("its keychain item") }
        do {
            try SMAppService.mainApp.unregister()
        } catch {
            // Never registered (setup was not finished) is the usual reason, and leaves nothing.
            Log.setup.notice("No login item to remove: \(error, privacy: .public)")
        }
        if !Self.resetSwitches(paths.bundleID) { left.append("its switches in System Settings") }
        do {
            try FileManager.default.trashItem(at: bundle, resultingItemURL: nil)
        } catch {
            Log.setup.error("Could not move the app to the Bin: \(error, privacy: .public)")
            left.append(bundle.path(percentEncoded: false))
        }
        Log.setup.notice("Removed Front Desk; \(left.count, privacy: .public) things stayed")
        return left
    }

    /// A record can be edited by other programs. Only fixed setup paths can be removed.
    /// Ancestors are opened without following links, and folders are removed only if empty.
    static func undo(
        _ written: Set<String>, home: URL, command: String, skill: Data?, chromeHost: Data? = nil
    ) -> [String] {
        let root = home.path(percentEncoded: false)
        let homeDescriptor = open(
            home.resolvingSymlinksInPath().path(percentEncoded: false), O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard homeDescriptor >= 0 else { return written.sorted() }
        defer { close(homeDescriptor) }

        let skills = [".claude", ".agents", ".gemini"].map { "\($0)/skills/computer" }
        let skillFiles = Set(skills.map { "\($0)/SKILL.md" })
        let commandFile = ".local/bin/computer"
        let hostFile = ChromeHostManifest.relativePath
        // Only the manifests folder itself: Front Desk never creates Chrome's own folders.
        let directories = Set(
            (skills + [".local/bin"]).flatMap { path in
                let parts = path.split(separator: "/")
                return parts.indices.map { parts[...$0].joined(separator: "/") }
            } + [ChromeHostManifest.folder])
        var left: [String] = []
        for path in written.sorted(by: { $0.count == $1.count ? $0 > $1 : $0.count > $1.count }) {
            guard path.hasPrefix(root + "/") else {
                left.append(path)
                continue
            }
            let relative = String(path.dropFirst(root.count + 1))
            guard
                skillFiles.contains(relative) || relative == commandFile || relative == hostFile
                    || directories.contains(relative)
            else {
                left.append(path)
                continue
            }
            let parts = relative.split(separator: "/").map(String.init)
            guard let leaf = parts.last else { continue }
            let parent = openParent(of: parts.dropLast(), in: homeDescriptor)
            guard parent >= 0 else {
                if errno != ENOENT { left.append(path) }
                continue
            }
            defer { close(parent) }
            var info = stat()
            guard fstatat(parent, leaf, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                if errno != ENOENT { left.append(path) }
                continue
            }
            let type = info.st_mode & S_IFMT
            let flag: Int32
            if relative == commandFile, type == S_IFLNK, linkTarget(leaf, in: parent) == command {
                flag = 0
            } else if skillFiles.contains(relative), type == S_IFREG, let skill,
                info.st_size == skill.count, matchesContents(skill, named: leaf, in: parent)
            {
                flag = 0
            } else if relative == hostFile, type == S_IFREG, let chromeHost,
                info.st_size == chromeHost.count, matchesContents(chromeHost, named: leaf, in: parent)
            {
                flag = 0
            } else if directories.contains(relative), type == S_IFDIR {
                flag = AT_REMOVEDIR
            } else {
                left.append(path)
                continue
            }
            if unlinkat(parent, leaf, flag) != 0 && errno != ENOENT { left.append(path) }
        }
        return left
    }

    private static func openParent(of parts: ArraySlice<String>, in root: Int32) -> Int32 {
        var directory = fcntl(root, F_DUPFD_CLOEXEC, 0)
        for part in parts where directory >= 0 {
            let next = openat(directory, part, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
            let failure = errno
            close(directory)
            errno = failure
            directory = next
        }
        return directory
    }

    private static func linkTarget(_ name: String, in parent: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let length = buffer.withUnsafeMutableBufferPointer { bytes in
            readlinkat(parent, name, bytes.baseAddress, bytes.count)
        }
        guard length > 0, length < buffer.count else { return nil }
        return String(decoding: buffer.prefix(length).map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    private static func matchesContents(_ skill: Data, named name: String, in parent: Int32) -> Bool {
        let descriptor = openat(parent, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var buffer = [UInt8](repeating: 0, count: skill.count + 1)
        let length = buffer.withUnsafeMutableBytes { bytes in
            read(descriptor, bytes.baseAddress, bytes.count)
        }
        return length == skill.count && skill.elementsEqual(buffer.prefix(length))
    }

    private func bundledSkill() -> Data? {
        do {
            return try Data(contentsOf: bundle.appending(path: "Contents/Resources/skill/SKILL.md"))
        } catch {
            Log.setup.error("Could not read the bundled skill for removal: \(error, privacy: .private)")
            return nil
        }
    }

    /// Removes one file or folder; returns its path when it stayed.
    private static func remove(_ url: URL) -> [String] {
        do {
            try FileManager.default.removeItem(at: url)
            return []
        } catch CocoaError.fileNoSuchFile {
            return []
        } catch {
            Log.setup.error("Could not remove \(url.path(percentEncoded: false), privacy: .public): \(error)")
            return [url.path(percentEncoded: false)]
        }
    }

    /// Clears both switches for this app. macOS may keep showing the row until the next restart.
    private static func resetSwitches(_ bundleID: String) -> Bool {
        let tccutil = Process()
        tccutil.executableURL = URL(filePath: "/usr/bin/tccutil")
        tccutil.arguments = ["reset", "All", bundleID]
        tccutil.standardOutput = FileHandle.nullDevice
        tccutil.standardError = FileHandle.nullDevice
        do {
            try tccutil.run()
        } catch {
            Log.setup.error("Could not reset the switches: \(error, privacy: .public)")
            return false
        }
        tccutil.waitUntilExit()
        return tccutil.terminationStatus == 0
    }
}
