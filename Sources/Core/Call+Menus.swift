// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// `menu <id> > Item > Sub`: a pop-up, a menu button or a web page's menu, opened and chosen from
/// in one call. A menu an agent opens in the background closes when its call ends, so an item ID
/// from one call's output is gone in the next; choosing in the same call never needs that ID.
extension Call {
    /// The element a menu path starts from, when its first part is an element ID rather than a
    /// menu bar title.
    static func menuOpener(_ path: [String]) -> ElementID? {
        guard path.count > 1, let first = path.first, first.allSatisfy(\.isASCII),
            let raw = Int(first), raw >= 0
        else { return nil }
        return ElementID(raw)
    }

    /// Clicks the opener, then each item of the path in the menu the previous click opened.
    func choose(from opener: ElementID, path: [String], line: Int?, _ run: inout Progress) async throws {
        let (focus, node) = try await target(opener, line: line, &run, for: .element(opener, writes: false))
        let before = focus.window.flatMap { run.state.revisions[$0] }
        let webMenu = before?.hasWebAreaAncestor(of: opener) == true
        if node.element.role == "AXPopUpButton", webMenu {
            guard path.count == 1, let option = path.first else {
                throw CallError.needsFront(app: focus.app.name, line: line)
            }
            try await deliver(.setValue(try locator(node, opener), option), focus, &run)
            // The write's transport receipt alone cannot tell us what the renderer selected.
            run.acted = true
            let (_, after) = try await look(&run, exactWindow: true)
            if after?.element(opener)?.element.value != option {
                run.notes.append(Self.noVisibleChange(after: "choosing “\(ElementText.clean(option))”"))
            }
            return
        }
        try await observing(
            focus, &run, target: (opener, line), effect: .click, step: Self.clicking(node.element, id: opener),
            stayInWindow: webMenu, input: { .clickElement(try locator($0, opener), Click()) })
        if run.finalObservation == nil {
            run.acted = true
            _ = try await look(&run, exactWindow: webMenu)
        }
        var previous = before
        var parent = opener
        var chosen: [String] = []
        for title in path {
            guard let window = run.state.current?.window, let revision = run.state.revisions[window] else {
                throw CallError.menuItemMissing(
                    app: focus.app.name, opener: opener, path: chosen, item: title, items: [])
            }
            let items = Self.menuItems(in: revision, under: parent, since: previous, first: chosen.isEmpty)
            guard let item = Self.item(titled: title, in: items) else {
                throw CallError.menuItemMissing(
                    app: focus.app.name, opener: opener, path: chosen, item: title,
                    items: items.filter { $0.enabled }.map(\.title))
            }
            guard item.enabled else {
                throw CallError.menuItemDisabled(app: focus.app.name, title: item.title, effect: .applied)
            }
            // Pressed from the read that showed it, with no other read between: a page's pop-up can
            // close a moment after it opens, and its items' tokens are only good while it is open.
            let node = revision.element(item.id)
            let press: EngineInput =
                if let node, let pick = ElementText.action(named: "Pick", on: node.element) {
                    .press(try locator(node, item.id), action: pick)
                } else {
                    .clickElement(try locator(node, item.id), Click())
                }
            if webMenu, chosen.count + 1 == path.count {
                // Only windows appearing after this choice can be its dialog. A browser can open
                // an unrelated window while the agent is still traversing the page's menu.
                let pid = focus.app.pid
                let known = try await AppFinder(engine: engine, mac: mac).windowNumbers(
                    of: pid, deadline: engineDeadline)
                run.windowsBefore[pid, default: []].formUnion(known)
            }
            do {
                try await deliver(press, SessionState.Focus(app: focus.app, window: window), &run)
            } catch CallError.elementGone {
                // A disappearing item only proves its locator expired. It can happen in any window.
                throw CallError.menuItemGone(app: focus.app.name, title: item.title)
            }
            chosen.append(title)
            // A submenu, or the next level of a path, is read once the item has opened it.
            if chosen.count < path.count {
                previous = revision
                parent = item.id
                _ = try await look(&run, exactWindow: webMenu)
            }
        }
    }

    struct MenuItem: Equatable {
        let id: ElementID
        let title: String
        let enabled: Bool
    }

    /// A submenu can be nested under the pressed item or published as a separate new menu.
    /// Its parent menu can remain visible and offer an unrelated choice with the same title.
    private static func menuItems(
        in revision: Revision, under parent: ElementID, since previous: Revision?, first: Bool
    ) -> [MenuItem] {
        func choices(_ nodes: [Revision.Rendered], into items: inout [MenuItem]) {
            for node in nodes {
                let element = node.element
                if element.role == "AXMenuItem" {
                    if let title = [element.title, element.description, element.value].compactMap({ $0 })
                        .first(where: { !$0.isEmpty })
                    {
                        items.append(MenuItem(id: node.id, title: title, enabled: element.enabled != false))
                    }
                } else {
                    choices(node.children, into: &items)
                }
            }
        }
        var items: [MenuItem] = []
        if let node = revision.element(parent) {
            choices(node.children, into: &items)
            if !items.isEmpty { return items }
        }
        choices(revision.roots, into: &items)
        let added = items.filter { previous?.contains($0.id) != true }
        return first && added.isEmpty ? items : added
    }

    /// The one item with this title: exactly, else ignoring case and a trailing ellipsis.
    static func item(titled title: String, in items: [MenuItem]) -> MenuItem? {
        let exact = items.filter { $0.title == title }
        if exact.count == 1 { return exact[0] }
        func loose(_ text: String) -> String {
            var text = text.trimmingCharacters(in: .whitespaces).lowercased()
            while text.hasSuffix("…") || text.hasSuffix(".") { text.removeLast() }
            return text
        }
        let close = items.filter { loose($0.title) == loose(title) }
        return close.count == 1 ? close[0] : nil
    }
}
