// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// What counts as the visible effect of an input, and what the agent hears when there is none.
extension Call {
    enum ClickEvidence {
        case receipt
        case change
        case navigation
        case pageMenuBar
    }

    /// What the agent hears when the window shows no sign of the input's effect. A click on a web
    /// row that only selected it says so: the row is selected, but nothing opened.
    static func unseenEffect(
        _ step: String, evidence: ClickEvidence, target: ElementID?, before: Revision?, after: Revision?
    ) -> String {
        if evidence == .navigation, let before, let after {
            // The row, or the row the clicked label sits in.
            var selected = false
            var current = target
            while let id = current, !selected {
                selected = after.element(id)?.element.selected == true && before.element(id)?.element.selected != true
                current = after.parents[id]
            }
            if selected {
                return "Selected it after \(step), but the window did not open it: its address did not change. "
                    + "The state below is current."
            }
            if !before.lines.elementsEqual(after.lines, by: { $0.depth == $1.depth && $0.text == $1.text }) {
                return "The window changed after \(step), but it did not open a new page: its address did not change. "
                    + "The state below is current."
            }
        }
        return noVisibleChange(after: step)
    }

    /// Web content can ignore a delivered click. For a navigation target,
    /// selection can also change while the main view stays on the same page.
    static func clickEvidence(_ id: ElementID, click: Click, in revision: Revision) -> ClickEvidence {
        var target: ElementID? = id
        var inNavigation = false
        var inMenu = click.button == .right
        var inMenuBar = false
        while let current = target {
            switch revision.element(current)?.element.role {
            case "AXWebArea":
                if inMenuBar && click == Click() { return .pageMenuBar }
                return inNavigation && !inMenu ? .navigation : .change
            case "AXMenuBar": inMenuBar = inMenu
            case "AXRow", "AXLink", "AXTab": inNavigation = true
            case "AXMenu", "AXMenuItem", "AXMenuBarItem", "AXMenuButton", "AXPopUpButton": inMenu = true
            default: break
            }
            target = revision.parents[current]
        }
        return .receipt
    }

    static func confirms(
        _ effect: ExpectedEffect, evidence: ClickEvidence, before: Revision?, after: Revision?,
        focusedBefore: FocusReading, focusedAfter: FocusReading, target: ElementID?
    ) -> Bool {
        switch effect {
        case .text(let text):
            guard let after, !text.isEmpty else { return false }
            if let before, before.window != after.window { return false }
            let oldField = before.flatMap { Self.focusedField($0.roots) }
            let newField = Self.focusedField(after.roots)
            if let old = focusedBefore.value ?? oldField?.value,
                let new = focusedAfter.value ?? newField?.value,
                let role = focusedBefore.focused?.role ?? oldField?.role,
                role == (focusedAfter.focused?.role ?? newField?.role),
                old != new, new.contains(text)
            {
                return true
            }
            // A background document can accept text while exposing no focused element.
            // Confirm an exact append to one stable text field in the intended window.
            guard let before, before.lineage == after.lineage else { return false }
            let expected = target ?? StateText.focusedElement(in: before, focus: focusedBefore)
            return after.lines.lazy.filter { line in
                guard expected == nil || expected == line.id,
                    let old = before.element(line.id)?.element, let new = after.element(line.id)?.element,
                    old.role == new.role, textRoles.contains(new.role), let value = new.value
                else { return false }
                return value == (old.value ?? String()) + text
            }.prefix(2).count == 1
        case .click:
            guard let before else { return false }
            guard let after else { return true }
            if before.window != after.window || before.window.title != after.window.title { return true }
            let urlsChanged = before.addresses != after.addresses
            if evidence == .navigation { return urlsChanged }
            let focusChanged: Bool
            if evidence == .change || evidence == .pageMenuBar {
                // Background delivery can make focus readable without changing it.
                // Compare identified elements, whose frames can also move independently.
                let oldID = StateText.focusedElement(in: before, focus: focusedBefore)
                let newID = StateText.focusedElement(in: after, focus: focusedAfter)
                let valueChanged =
                    if let old = focusedBefore.value, let new = focusedAfter.value { old != new } else { false }
                focusChanged =
                    before.lineage == after.lineage && oldID != nil && newID != nil
                    && (oldID != newID || valueChanged)
            } else {
                focusChanged = focusedBefore != focusedAfter
            }
            // Compare what the agent sees, ignoring refreshed element IDs and tokens.
            return urlsChanged || focusChanged
                || !before.lines.elementsEqual(after.lines, by: { $0.depth == $1.depth && $0.text == $1.text })
        }
    }

    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"]

    static func focusedField(_ nodes: [Revision.Rendered]) -> Element? {
        for node in nodes {
            if node.element.focused, textRoles.contains(node.element.role) {
                return node.element
            }
            if let child = focusedField(node.children) { return child }
        }
        return nil
    }
}
