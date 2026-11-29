// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// A shorter view of the revision for the default output. The full tree and its action IDs
/// remain available to full state, find and code.
struct WindowText {
    var lines: [Revision.Line] = []
    var more: [ElementID: Int] = [:]

    init(_ revision: Revision) {
        append(revision.roots, depth: 0, parent: nil, isList: false, omittedChildren: 0)
    }

    private mutating func append(
        _ siblings: [Revision.Rendered], depth: Int, parent: ElementID?, isList: Bool, omittedChildren: Int
    ) {
        let displayed: ArraySlice<Revision.Rendered>
        if let parent, omittedChildren > 0 {
            more[parent] = omittedChildren
            displayed = siblings[...]
        } else if isList, let parent, siblings.count > Limits.childPreview {
            more[parent] = siblings.count - Limits.childPreview
            displayed = siblings.prefix(Limits.childPreview)
        } else {
            displayed = siblings[...]
        }

        var run: [String] = []
        var characters = 0
        var first: Revision.Rendered?
        for node in displayed {
            if let text = Self.plainText(node) {
                let size = text.count + 1
                if characters + size > Limits.valueCharacters {
                    finishTextRun(&run, first: &first, depth: depth, parent: parent)
                    characters = 0
                }
                if first == nil { first = node }
                run.append(text)
                characters += size
                continue
            }
            finishTextRun(&run, first: &first, depth: depth, parent: parent)
            characters = 0
            var children = node.children
            if node.element.role == "AXLink", children.count == 1,
                let label = Self.plainText(children[0]),
                [node.element.title, node.element.description, node.element.value]
                    .compactMap({ $0 }).map(ElementText.clean).contains(label)
            {
                // Keep the link's action and URL, and omit its duplicate text line.
                children = []
            }
            lines.append(.init(id: node.id, depth: depth, text: node.text, parent: parent))
            append(
                children, depth: depth + 1, parent: node.id, isList: Self.listRoles.contains(node.element.role),
                omittedChildren: node.element.omittedChildren)
        }
        finishTextRun(&run, first: &first, depth: depth, parent: parent)
    }

    /// Use the line's already escaped and bounded value. A row with metadata, focus, or an action
    /// must stay independent, including text used as an input target by web apps.
    private static func plainText(_ node: Revision.Rendered) -> String? {
        let element = node.element
        guard element.role == "AXStaticText", element.locator == nil, element.actions.isEmpty,
            !element.focused, node.children.isEmpty,
            element.title?.isEmpty != false, element.description?.isEmpty != false,
            element.help?.isEmpty != false, element.placeholder?.isEmpty != false,
            element.valueDescription?.isEmpty != false, element.url?.isEmpty != false,
            ElementText.states(element).isEmpty
        else { return nil }
        let prefix = ElementText.roleWord(element) + " Value: "
        guard node.text.hasPrefix(prefix) else { return nil }
        return String(node.text.dropFirst(prefix.count))
    }

    private mutating func finishTextRun(
        _ run: inout [String], first: inout Revision.Rendered?, depth: Int, parent: ElementID?
    ) {
        guard let node = first else { return }
        let text = run.count == 1 ? node.text : "text Value: " + AppInstructions.neutralise(run.joined(separator: " "))
        lines.append(.init(id: node.id, depth: depth, text: text, parent: parent))
        first = nil
        run.removeAll(keepingCapacity: true)
    }

    private static let listRoles = ["AXList", "AXTable", "AXOutline", "AXTree"]

    func overflowText(since previous: [ElementID: Int]?) -> [String] {
        let previous = previous ?? [:]
        let changed = Set(more.keys).union(previous.keys).sorted()
        return changed.compactMap { id in
            let count = more[id, default: 0]
            guard count != previous[id, default: 0] else { return nil }
            if count == 0 {
                guard lines.contains(where: { $0.id == id }) else { return nil }
                return "The list under \(id) no longer has hidden rows in its preview."
            }
            return
                "\(StateText.count(count)) more children under \(id). Use `computer find <words>` or scroll."
        }
    }
}
