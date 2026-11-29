// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// A shorter view of the revision for the default output. The full tree and its action IDs
/// remain available to full state, find and code.
struct WindowText {
    var lines: [Revision.Line] = []
    var more: [ElementID: Int] = [:]

    init(_ revision: Revision) {
        append(revision.roots, depth: 0, parent: nil)
    }

    private mutating func append(_ siblings: [Revision.Rendered], depth: Int, parent: ElementID?) {
        let displayed: ArraySlice<Revision.Rendered>
        if let parent, siblings.count > Limits.childPreview {
            more[parent] = siblings.count - Limits.childPreview
            displayed = siblings.prefix(Limits.childPreview)
        } else {
            displayed = siblings[...]
        }

        var run: [String] = []
        var first: Revision.Rendered?
        for node in displayed {
            if let text = Self.plainText(node) {
                if first == nil { first = node }
                run.append(text)
                continue
            }
            finishTextRun(&run, first: &first, depth: depth, parent: parent)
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
            append(children, depth: depth + 1, parent: node.id)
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

    static func overflowText(_ id: ElementID, count: Int) -> String {
        "\(StateText.count(count)) more children under \(id). Use `computer state --full` or `computer find <words>`."
    }
}
