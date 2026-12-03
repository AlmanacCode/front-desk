// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
import Foundation
import Wire

/// Discovers which Chromium browser and profile launched this Native Messaging bridge.
enum BrowserProfileDiscovery {
    struct Identity: Sendable, Equatable {
        let browser: String
        let profile: String
    }

    private struct LocalState: Decodable {
        struct ProfileSection: Decodable {
            let infoCache: [String: ProfileEntry]?
            let lastUsed: String?

            private enum CodingKeys: String, CodingKey {
                case infoCache = "info_cache"
                case lastUsed = "last_used"
            }
        }
        struct ProfileEntry: Decodable {
            let name: String?
            let gaiaName: String?
            let userName: String?

            private enum CodingKeys: String, CodingKey {
                case name
                case gaiaName = "gaia_name"
                case userName = "user_name"
            }
        }
        let profile: ProfileSection?
    }

    private struct KnownBrowser {
        let matchToken: String
        let displayName: String
        let userDataRelativePath: String
    }

    private static let knownBrowsers: [KnownBrowser] = [
        KnownBrowser(
            matchToken: "Google Chrome Canary", displayName: "Chrome Canary",
            userDataRelativePath: "Library/Application Support/Google/Chrome Canary"),
        KnownBrowser(
            matchToken: "Google Chrome Beta", displayName: "Chrome Beta",
            userDataRelativePath: "Library/Application Support/Google/Chrome Beta"),
        KnownBrowser(
            matchToken: "Google Chrome", displayName: "Chrome",
            userDataRelativePath: "Library/Application Support/Google/Chrome"),
        KnownBrowser(
            matchToken: "Brave Browser", displayName: "Brave",
            userDataRelativePath: "Library/Application Support/BraveSoftware/Brave-Browser"),
        KnownBrowser(
            matchToken: "Microsoft Edge", displayName: "Edge",
            userDataRelativePath: "Library/Application Support/Microsoft Edge"),
        KnownBrowser(
            matchToken: "Arc", displayName: "Arc",
            userDataRelativePath: "Library/Application Support/Arc/User Data"),
        KnownBrowser(
            matchToken: "Vivaldi", displayName: "Vivaldi",
            userDataRelativePath: "Library/Application Support/Vivaldi"),
        KnownBrowser(
            matchToken: "Chromium", displayName: "Chromium",
            userDataRelativePath: "Library/Application Support/Chromium"),
    ]

    static func detect(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Identity {
        let parentPath = processPath(pid: getppid())
        let matched = knownBrowsers.first { parentPath.contains($0.matchToken) }
        let browserName = matched?.displayName ?? "Chrome"
        guard let rel = matched?.userDataRelativePath else {
            return Identity(browser: browserName, profile: "Default")
        }
        let userData = home.appending(path: rel, directoryHint: .isDirectory)
        let profileDir = detectProfileDirectory(userData: userData)
        let label = resolveProfileLabel(userData: userData, directory: profileDir)
        return Identity(browser: browserName, profile: label)
    }

    /// Reads Chrome's `Local State` to turn a directory name like `Profile 1` into its human name.
    static func resolveProfileLabel(userData: URL, directory: String?) -> String {
        let localStateURL = userData.appending(path: "Local State")
        let decoded: LocalState
        do {
            let data = try Data(contentsOf: localStateURL)
            decoded = try JSONDecoder().decode(LocalState.self, from: data)
        } catch {
            return directory ?? "Default"
        }
        guard let cache = decoded.profile?.infoCache else {
            return directory ?? "Default"
        }
        let key = directory ?? decoded.profile?.lastUsed ?? "Default"
        guard let entry = cache[key] else { return key }
        let name = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let gaia = entry.gaiaName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let name, !name.isEmpty, let gaia, !gaia.isEmpty, !name.contains("—"),
            name.lowercased() != gaia.lowercased()
        {
            return "\(name) — \(gaia)"
        }
        if let name, !name.isEmpty { return name }
        if let gaia, !gaia.isEmpty { return gaia }
        return key
    }

    /// Attempts to infer the profile directory from the current working directory or environment.
    private static func detectProfileDirectory(userData: URL) -> String? {
        let cwd = FileManager.default.currentDirectoryPath
        let base = userData.path(percentEncoded: false)
        if cwd.hasPrefix(base) {
            let suffix = cwd.dropFirst(base.count).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let first = suffix.split(separator: "/").first.map(String.init)
            if let first, !first.isEmpty { return first }
        }
        return nil
    }

    private static func processPath(pid: pid_t) -> String {
        guard pid > 0 else { return "Chrome" }
        var buf = [CChar](repeating: 0, count: 4096)
        let len = proc_pidpath(pid, &buf, UInt32(buf.count))
        guard len > 0 else { return "Chrome" }
        return String(decoding: buf.prefix(Int(len)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
