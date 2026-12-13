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

    /// Opening a remote picker menu can take the keyboard even while the person's
    /// front app stays visible. Check every route before the first press.
    func checkMenuOpener(_ node: Revision.Rendered, _ focus: SessionState.Focus, line: Int?) async throws {
        if ["AXPopUpButton", "AXMenuButton"].contains(node.element.role), let window = focus.window,
            await mac.keyboard.reachesRemotePanel(focus.app.pid, window.number)
        {
            throw CallError.needsFront(app: focus.app.name, line: line)
        }
    }

    /// Clicks the opener, then each item of the path in the menu the previous click opened.
    func choose(from opener: ElementID, path: [String], line: Int?, _ run: inout Progress) async throws {
        let (focus, node) = try await target(opener, line: line, &run, for: .element(opener, writes: false))
        let revision = focus.window.flatMap { run.state.revisions[$0] }
        if node.element.role == "AXPopUpButton", let revision,
            revision.hasWebAreaAncestor(of: opener)
        {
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
        try await checkMenuOpener(node, focus, line: line)
        let before = revision?.ids ?? []
        try await observing(
            focus, &run, target: (opener, line), effect: .click, step: Self.clicking(node.element, id: opener),
            input: { .clickElement(try locator($0, opener), Click()) })
        if run.finalObservation == nil {
            run.acted = true
            _ = try await look(&run, exactWindow: false)
        }
        var chosen: [String] = []
        for title in path {
            guard let window = run.state.current?.window, let revision = run.state.revisions[window] else {
                throw CallError.menuItemMissing(
                    app: focus.app.name, opener: opener, path: chosen, item: title, items: [])
            }
            let items = Self.menuItems(in: revision, new: revision.ids.subtracting(before))
            guard let item = Self.item(titled: title, in: items) else {
                throw CallError.menuItemMissing(
                    app: focus.app.name, opener: opener, path: chosen, item: title, items: items.map(\.title))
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
            do {
                try await deliver(press, SessionState.Focus(app: focus.app, window: window), &run)
            } catch CallError.elementGone {
                // The pop-up closed again as soon as the click that opened it ended: a page's
                // `<select>` in a window behind the person's does. Only the front keeps it open,
                // so the person is asked to choose; keys would reach the form (Return submits it).
                throw CallError.needsFront(app: focus.app.name, line: line)
            }
            chosen.append(title)
            // A submenu, or the next level of a path, is read once the item has opened it.
            if chosen.count < path.count { _ = try await look(&run, exactWindow: false) }
        }
    }

    struct MenuItem: Equatable {
        let id: ElementID
        let title: String
    }

    /// The menu items the window shows, those the opener's click added first: a page can keep
    /// other menus in its tree.
    static func menuItems(in revision: Revision, new: Set<ElementID>) -> [MenuItem] {
        let all = revision.lines.compactMap { line -> MenuItem? in
            guard let element = revision.element(line.id)?.element, element.role == "AXMenuItem",
                let title = [element.title, element.description, element.value].compactMap({ $0 })
                    .first(where: { !$0.isEmpty })
            else { return nil }
            return MenuItem(id: line.id, title: title)
        }
        let added = all.filter { new.contains($0.id) }
        return added.isEmpty ? all : added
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
