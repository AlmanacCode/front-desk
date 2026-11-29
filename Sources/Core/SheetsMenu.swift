// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Wire

/// Chrome delivers pointer events to the Sheets menu bar in the background, but the bar
/// can blur and close immediately. Sheets exposes shortcuts for opening its top-level menus.
enum SheetsMenu {
    case open(Character, page: ElementID)
    case fileImport
    case fileDownload(page: ElementID)

    static func route(
        for node: Element?, page: ElementID, inPopup: Bool, in revision: Revision, app: App, click: Click
    ) -> Self? {
        guard revision.complete, click == Click(),
            app.isGoogleChrome,
            let node, node.enabled != false, let title = node.title
        else { return nil }
        let route: Self
        if inPopup {
            switch title {
            case "Import i": route = .fileImport
            case "Download d", "Download d ►": route = .fileDownload(page: page)
            default: return nil
            }
        } else {
            guard let key = keys[title] else { return nil }
            route = .open(key, page: page)
        }
        return onlyPage(page, in: revision.roots) ? route : nil
    }

    /// Top-level menus and Download stay on the original page. Import can open another window.
    var staysOnPage: Bool {
        switch self {
        case .open, .fileDownload: true
        case .fileImport: false
        }
    }

    var chord: KeyChord {
        switch self {
        case .open(let key, _): return KeyChord(modifiers: [.control, .option], key: .character(key))
        case .fileImport: return KeyChord(key: .character("i"))
        case .fileDownload: return KeyChord(key: .character("d"))
        }
    }

    var fileItemTitles: [String]? {
        switch self {
        case .open: nil
        case .fileImport: ["Import i"]
        case .fileDownload: ["Download d", "Download d ►"]
        }
    }

    func showsResult(_ after: Revision?, since before: Revision) -> Bool {
        guard before.complete, let after else { return false }
        switch self {
        case .open(_, let page), .fileDownload(let page):
            guard after.window == before.window, after.lineage == before.lineage,
                let newPage = after.element(page), newPage.element.role == "AXWebArea",
                let oldPage = before.element(page), oldPage.element.role == "AXWebArea"
            else { return false }
            let current = Self.popupTitles(newPage.children)
            guard !current.isEmpty else { return false }
            let previous = Self.popupTitles(oldPage.children)
            if case .fileDownload = self {
                let format: (String) -> Bool = { $0.contains("(.xlsx)") }
                return current.contains(where: format) && !previous.contains(where: format)
            }
            return !current.isSubset(of: previous)
        case .fileImport:
            func dialog(_ node: Revision.Rendered) -> Bool {
                let element = node.element
                return
                    (element.role == "AXDialog" || element.role == "AXSheet"
                    || element.subrole == "AXDialog" || element.subrole == "AXApplicationDialog")
                    && (element.title ?? element.description)?.range(
                        of: #"\bImport\b"#, options: [.caseInsensitive, .regularExpression]) != nil
            }
            return before.firstElement(where: dialog) == nil && after.firstElement(where: dialog) != nil
        }
    }

    /// Sheets can remove an old popup while its new opener loses focus. Only a new choice
    /// inside a popup on the original page distinguishes opening a menu from dismissing one.
    private static func popupTitles(_ nodes: [Revision.Rendered]) -> Set<String> {
        var titles = Set<String>()
        func visit(_ nodes: [Revision.Rendered], inMenu: Bool) {
            for node in nodes where node.element.role != "AXWebArea" {
                let role = node.element.role
                if inMenu, role == "AXMenuItem", let title = node.element.title, !title.isEmpty {
                    titles.insert(title)
                }
                visit(node.children, inMenu: inMenu || role == "AXMenu")
            }
        }
        visit(nodes, inMenu: false)
        return titles
    }

    static func isSpreadsheet(_ document: String?) -> Bool {
        guard let document, let url = URLComponents(string: document),
            url.scheme?.lowercased() == "https", url.host?.lowercased() == "docs.google.com",
            url.user == nil, url.password == nil, url.port == nil || url.port == 443
        else { return false }
        let path = url.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
        guard path.count >= 4, path[0].isEmpty, path[1] == "spreadsheets" else { return false }
        if path[2] == "d" { return !path[3].isEmpty }
        return path.count >= 6 && path[2] == "u" && Int(path[3]) != nil && path[4] == "d" && !path[5].isEmpty
    }

    private static let keys: [String: Character] = [
        "File": "f", "Edit": "e", "View": "v", "Insert": "i", "Format": "o", "Data": "d", "Tools": "t", "Form": "m",
    ]

    private static func onlyPage(_ page: ElementID, in roots: [Revision.Rendered]) -> Bool {
        var found = false
        func containsOtherPage(_ nodes: [Revision.Rendered]) -> Bool {
            for node in nodes {
                if node.element.role == "AXWebArea" {
                    if node.id != page { return true }
                    found = true
                } else if containsOtherPage(node.children) {
                    return true
                }
            }
            return false
        }
        return !containsOtherPage(roots) && found
    }
}
