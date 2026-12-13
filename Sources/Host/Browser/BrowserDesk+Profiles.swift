// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Wire

extension BrowserDesk {
    func findTab(tabID: Int, profileFilter: String?) async -> (String, BrowserTabInfo)? {
        let keys = matchingProfileKeys(filter: profileFilter)
        var match: (String, BrowserTabInfo)?
        for key in keys {
            if keys.count > 1 || links[key]?.tabs.contains(where: { $0.tabID == tabID }) != true {
                guard await refreshTabs(for: key) == nil else { return nil }
            }
            if let found = links[key]?.tabs.first(where: { $0.tabID == tabID }) {
                guard match == nil else { return nil }
                match = (key, found)
            }
        }
        return match
    }

    func matchingProfileKeys(filter: String?) -> [String] {
        let connected = links.values.filter { $0.instanceID != nil }
        guard let filter else { return connected.map(\.key) }
        let needle = filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        // A stale selector must never resolve to a different account by substring.
        return connected.filter {
            $0.slug.lowercased() == needle || $0.key.lowercased() == needle
                || $0.profile.lowercased() == needle || $0.browser.lowercased() == needle
        }.map(\.key)
    }

    func resolveProfileKey(filter: String?) -> String? {
        let matches = matchingProfileKeys(filter: filter)
        return matches.count == 1 ? matches.first : nil
    }

    func profileSelectionFailure() -> BrowserReply {
        BrowserReply(
            output: "",
            problem: Problem(
                .appNotFound,
                detail: "Choose one connected profile. Run `computer browsers` and use its ID with --profile."))
    }

    /// Only a successful, complete reply can establish that a profile has no tabs.
    func refreshTabs(for key: String) async -> Problem? {
        switch await sendRPC(to: key, method: "tabs.list", params: .object([:])) {
        case .failure(let problem): return problem
        case .success(let value):
            guard updateTabs(for: key, from: value) else {
                return Problem(.appNotResponding, detail: "Chrome could not list all tabs. Refresh the tab list.")
            }
            return nil
        }
    }

    @discardableResult
    func updateTabs(for profileKey: String, from value: JSONValue) -> Bool {
        guard let link = links[profileKey],
            case .object(let dict) = value,
            case .array(let items) = dict["tabs"]
        else { return false }
        let browser = link.browser
        let profile = link.profile
        let tabs = items.compactMap { item -> BrowserTabInfo? in
            guard let tabID = intField(item, "tabId") else { return nil }
            return BrowserTabInfo(
                profileID: profileKey,
                browser: browser,
                profile: profile,
                tabID: tabID,
                windowID: intField(item, "windowId") ?? -1,
                title: stringField(item, "title"),
                url: stringField(item, "url"),
                active: boolField(item, "active"),
                pinned: boolField(item, "pinned"),
                attached: boolField(item, "attached"))
        }
        guard tabs.count == items.count else { return false }
        link.tabs = tabs
        return true
    }
}
