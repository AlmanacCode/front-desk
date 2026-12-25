// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Security
import Wire

/// Where the user's "Keep agents out of" choices live: one item in their login keychain, written by
/// Front Desk. macOS lets only the app that made an item read or change it without asking the
/// user, and Front Desk's code signature names it, so an agent with a shell cannot weaken the
/// list with `defaults write` or by editing a file; `security` would put a macOS prompt in front of
/// the user first.
///
/// What this does not stop: deleting the item, which leaves the stricter defaults in force, and a
/// program that deletes it and plants its own. That takes deliberate work on the keychain, and the
/// user sees the result in the menu.
enum KeepOutStore {
    enum Loaded: Equatable {
        /// The user never changed anything.
        case defaults
        case choices(ProtectedApps.Choices)
        /// The item is there and cannot be read; the defaults apply until the user chooses again.
        case unreadable
    }

    static func load(bundleID: String) -> Loaded {
        var query = baseQuery(bundleID)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return .defaults }
        guard status == errSecSuccess, let data = result as? Data else {
            Log.setup.error("Could not read the kept-out apps from the keychain: \(status, privacy: .public)")
            return .unreadable
        }
        do {
            return .choices(try JSONDecoder().decode(ProtectedApps.Choices.self, from: data))
        } catch {
            Log.setup.error("The kept-out apps in the keychain are unreadable: \(error, privacy: .public)")
            return .unreadable
        }
    }

    /// Returns false when the keychain refused; the choice then holds until Front Desk restarts.
    static func save(_ choices: ProtectedApps.Choices, bundleID: String) -> Bool {
        let data: Data
        do {
            data = try JSONEncoder().encode(choices)
        } catch {
            Log.setup.error("Could not encode the kept-out apps: \(error, privacy: .public)")
            return false
        }
        let query = baseQuery(bundleID)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData] = data
            item[kSecAttrLabel] = "\(Product.name): apps agents are kept out of"
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            Log.setup.error("Could not save the kept-out apps to the keychain: \(status, privacy: .public)")
            return false
        }
        return true
    }

    /// Remove Front Desk: the item goes with the app. Returns false when the keychain refused.
    static func remove(bundleID: String) -> Bool {
        let status = SecItemDelete(baseQuery(bundleID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            Log.setup.error("Could not remove the kept-out apps from the keychain: \(status, privacy: .public)")
            return false
        }
        return true
    }

    private static func baseQuery(_ bundleID: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "\(bundleID).keep-out", kSecAttrAccount: "choices"]
    }
}
