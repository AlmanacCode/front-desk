// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Wire

/// Chrome's local picker is for the owner during setup. It cannot tell us
/// which account a live extension controls. Only the bridge can do that.
struct ChromeProfile: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let lastActive: Bool

    static var root: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/Google/Chrome", directoryHint: .isDirectory)
    }

    private struct State: Decodable {
        struct Profile: Decodable {
            struct Entry: Decodable {
                let name: String?
                let isOmitted: Bool?
            }
            let infoCache: [String: Entry]
            let lastActiveProfiles: [String]?
            let lastUsed: String?
        }
        let profile: Profile
    }

    static func choices() async -> [ChromeProfile] { read() }

    func needsSetup() async -> Bool { missingExtension() }

    static func read(at root: URL = root) -> [ChromeProfile] {
        guard let state = decode(State.self, at: root.appending(path: "Local State")) else { return [] }
        let info = state.profile
        let recent = Set(info.lastActiveProfiles ?? [])
        let rows = info.infoCache.compactMap { id, entry -> ChromeProfile? in
            guard entry.isOmitted != true, id == "Default" || id.wholeMatch(of: /Profile [0-9]+/) != nil else {
                return nil
            }
            let dir = root.appending(path: id, directoryHint: .isDirectory)
            do {
                let attrs = try dir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard attrs.isDirectory == true, attrs.isSymbolicLink != true else { return nil }
            } catch {
                // Chrome can retain an entry after deleting its directory.
                return nil
            }
            let label = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? id
            return ChromeProfile(id: id, name: label.isEmpty ? id : label, lastActive: recent.contains(id))
        }
        return rows.sorted {
            if $0.lastActive != $1.lastActive { return $0.lastActive }
            if $0.id == info.lastUsed { return $1.id != info.lastUsed }
            if $1.id == info.lastUsed { return false }
            return $0.id.localizedStandardCompare($1.id) == .orderedAscending
        }
    }

    private struct Preferences: Decodable {
        struct Extensions: Decodable {
            struct Entry: Decodable {}
            let settings: [String: Entry]
        }
        let extensions: Extensions
    }

    /// An absent or unreadable file is inconclusive. Never use a preference
    /// entry as proof the extension is enabled or connected.
    func missingExtension(at root: URL = root) -> Bool {
        let file = root.appending(path: id).appending(path: "Secure Preferences")
        guard let prefs = Self.decode(Preferences.self, at: file),
            !prefs.extensions.settings.isEmpty
        else { return false }
        return prefs.extensions.settings[BrowserIdentity.extensionID] == nil
    }

    private static func decode<T: Decodable>(_ type: T.Type, at url: URL) -> T? {
        do {
            let attrs = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
            guard attrs.isRegularFile == true, attrs.isSymbolicLink != true,
                let size = attrs.fileSize, size <= 4_194_304
            else { return nil }
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            return try decoder.decode(type, from: Data(contentsOf: url))
        } catch {
            // An unreadable profile cannot support a setup recommendation.
            return nil
        }
    }
}
