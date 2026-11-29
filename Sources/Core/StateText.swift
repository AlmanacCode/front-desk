// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// The text an agent reads about a window: a full tree, what changed since its last output, or a
/// line saying nothing did, followed by the focus or selection.
public enum StateText {
    /// What one output printed of a window, which the next output's diff is taken against, and
    /// what an input checks a changed window against (`ChangeCheck`).
    public struct Baseline: Sendable, Equatable {
        public let texts: [ElementID: String]
        public let title: String
        public let addresses: [String]
        public let frame: Rect?
        /// The element the output named as having the keyboard focus.
        public let focused: ElementID?

        let complete: Bool

        public init(_ revision: Revision, focused: ElementID? = nil) {
            complete = revision.complete
            texts = Dictionary(revision.lines.map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
            title = revision.window.title
            addresses = revision.addresses
            frame = ChangeCheck.frame(of: revision)
            self.focused = focused
        }
    }

    public static func header(_ revision: Revision) -> String {
        let title = "Window \"\(ElementText.clean(revision.window.title))\" in \(ElementText.clean(revision.appName))."
        return revision.complete ? title : "\(title) Some controls may be missing from this read."
    }

    /// The state of an app with no window open: what to run to open one. Everything else in the
    /// app needs a window; its menu bar and the shortcuts of its menu items work without one.
    /// An app this call opened, still without a window: it may be drawing one, or show none until
    /// asked.
    public static func opening(app: String) -> String {
        let app = ElementText.clean(app)
        return "App: \(app). \(app) just opened and has no window yet. Run `computer state` in a moment; if it "
            + "still has none, open one from its menu bar with `computer menu File > New`."
    }

    public static func noWindow(app: String) -> String {
        let app = ElementText.clean(app)
        return "App: \(app). \(app) has no open window. Open one from its menu bar with `computer menu File > New` "
            + "(the item may be New Window, New Note or New Document) or its shortcut, usually `computer key super+n`."
    }

    /// Said before a hidden app's window: it reads as usual and its elements take their own
    /// actions, but nothing that would show it runs.
    public static func hidden(app: String) -> String {
        let app = ElementText.clean(app)
        return "\(app) is hidden. Read it and use element IDs (click, set, select, action); typing, keys, menus and "
            + "clicks at a point would have to show it, which only the user does."
    }

    public static func full(_ revision: Revision) -> [String] {
        revision.lines.map { String(repeating: "\t", count: $0.depth) + "\($0.id) \($0.text)" }
    }

    /// What changed since `baseline`, or nil when listing it would take as many lines as the full
    /// tree, which is then printed instead. `~` marks a changed element, `+` an added one with its
    /// subtree; removed elements are summarised by ID, listing only IDs the agent has seen.
    public static func diff(_ revision: Revision, since baseline: Baseline, seen: Set<ElementID>) -> Diff? {
        guard baseline.complete || !revision.complete else { return nil }
        var lines: [String] = []
        var matched = 0
        for line in revision.lines {
            let old = baseline.texts[line.id]
            if old != nil { matched += 1 }
            guard old != line.text else { continue }
            // A row omitted by a partial baseline may have existed before this read.
            let marker = old != nil ? "~" : (baseline.complete ? "+" : "")
            let indent = String(repeating: "\t", count: line.depth)
            lines.append("\(marker)\(indent)\(line.id) \(line.text)")
        }
        let removed: [ElementID]
        // Each rendered row has a distinct ID. Only search for removals when an old ID is missing.
        if revision.complete, matched < baseline.texts.count {
            let current = revision.ids
            removed = baseline.texts.keys.filter { !current.contains($0) && seen.contains($0) }
        } else {
            removed = []
        }
        if lines.isEmpty && removed.isEmpty { return Diff(lines: [], removed: []) }
        guard lines.count + (removed.isEmpty ? 0 : 1) < revision.lines.count else { return nil }
        return Diff(lines: lines, removed: removed.sorted())
    }

    public struct Diff: Sendable, Equatable {
        public let lines: [String]
        public let removed: [ElementID]

        public var isEmpty: Bool { lines.isEmpty && removed.isEmpty }

        public func text(for revision: Revision) -> String {
            outputLines(for: revision).joined(separator: "\n")
        }

        func outputLines(for revision: Revision) -> [String] {
            let title = ElementText.clean(revision.window.title)
            if !revision.complete {
                let header = "Partial read of window \"\(title)\". Some controls may be missing."
                return [header] + lines
            }
            if isEmpty { return ["No changes in window \"\(title)\"."] }
            var text = ["Updates in window \"\(title)\" (~ changed, + added)."]
            if !removed.isEmpty { text.append("Removed IDs: \(ElementID.ranges(removed))") }
            return text + lines
        }
    }

    /// Focus identifies the receiver for keys. Selection can refer to a different part of the window.
    public static func trailer(_ revision: Revision, focus: FocusReading) -> String? {
        var parts: [String] = []
        if let node = focusedNode(in: revision, focus: focus) {
            parts.append("Focus: \(node.id) \(node.text)")
        }

        if let text = focus.selectedText, !text.isEmpty {
            parts.append("Text selection:\n```\n\(AppInstructions.neutralise(text))\n```\n\n\(selectionNote)")
        } else if !focus.selected.isEmpty {
            let lines = selectedNodes(in: revision, focus: focus).map { "\($0.id) \($0.text)" }
            if !lines.isEmpty {
                parts.append("Selected elements:\n\(lines.joined(separator: "\n"))\n\n\(selectionNote)")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    static func focusedElement(in revision: Revision, focus: FocusReading) -> ElementID? {
        focusedNode(in: revision, focus: focus)?.id
    }

    /// Missing siblings in a partial walk cannot establish a change. A field's own value
    /// can, when the independent focus reading identifies and corroborates it in both trees.
    static func focusedValueChanged(
        from old: FocusReading, in before: Revision, to new: FocusReading, in after: Revision
    ) -> Bool {
        guard before.lineage == after.lineage,
            let oldValue = old.value, let newValue = new.value, oldValue != newValue,
            let lhs = focusedNode(in: before, focus: old), let rhs = focusedNode(in: after, focus: new),
            lhs.id == rhs.id, lhs.element.role == rhs.element.role,
            let oldFocus = old.focused, let newFocus = new.focused,
            lhs.element.role == oldFocus.role, lhs.element.frame == oldFocus.frame,
            rhs.element.role == newFocus.role, rhs.element.frame == newFocus.frame
        else { return false }
        // The tree omits empty strings. Only the independent AX read can establish
        // that an omitted value was actually empty.
        func agrees(_ treeValue: String?, with measured: String) -> Bool {
            treeValue == measured || (treeValue == nil && measured.isEmpty)
        }
        return agrees(lhs.element.value, with: oldValue) && agrees(rhs.element.value, with: newValue)
    }

    /// Compare identified controls. A background app may start reporting its focus or move a
    /// control's frame without handling the input.
    static func focusChanged(
        from old: FocusReading, in before: Revision, to new: FocusReading, in after: Revision, includingSelection: Bool
    ) -> Bool {
        guard before.lineage == after.lineage else { return false }
        if let oldID = focusedElement(in: before, focus: old), let newID = focusedElement(in: after, focus: new) {
            if oldID != newID { return true }
            if let lhs = old.value, let rhs = new.value, lhs != rhs { return true }
            if includingSelection, let lhs = old.selectedText, let rhs = new.selectedText, lhs != rhs { return true }
        }
        guard includingSelection, !old.selected.isEmpty, !new.selected.isEmpty else { return false }
        let lhs = selectedNodes(in: before, focus: old).map(\.id)
        let rhs = selectedNodes(in: after, focus: new).map(\.id)
        return lhs.count == old.selected.count && rhs.count == new.selected.count && lhs != rhs
    }

    static let selectionNote = "Use the request to decide whether it refers to this selection."

    private static func focusedNode(in revision: Revision, focus: FocusReading) -> Revision.Rendered? {
        revision.firstElement { $0.element.focused }
            ?? focus.focused.flatMap { focused in
                revision.firstElement { $0.element.role == focused.role && $0.element.frame == focused.frame }
            }
    }

    private struct SelectionKey: Hashable {
        let role: String
        let frame: Rect
    }

    /// Walk in display order and consume each match once. Overlapping elements with
    /// identical roles and frames resolve to the first one, as they do for focus.
    private static func selectedNodes(in revision: Revision, focus: FocusReading) -> [Revision.Rendered] {
        var pending = Set(focus.selected.map { SelectionKey(role: $0.role, frame: $0.frame) })
        var matches: [Revision.Rendered] = []
        func visit(_ nodes: [Revision.Rendered]) {
            for node in nodes {
                guard !pending.isEmpty else { return }
                if let frame = node.element.frame,
                    pending.remove(SelectionKey(role: node.element.role, frame: frame)) != nil
                {
                    matches.append(node)
                }
                visit(node.children)
            }
        }
        visit(revision.roots)
        return matches
    }

    /// `find`: every element whose line has all the words, in any order or case, with its parents
    /// and children, in tree order, up to `limit` matches.
    public static func find(_ words: String, in revision: Revision, limit: Int) -> (text: String, shown: Set<ElementID>)
    {
        let matches = matching(words, in: revision)
        let matched = Set(matches.prefix(limit).map(\.id))
        var shown = matched
        // Children follow their parents in printed order. A reverse pass reaches every
        // ancestor, including those shared by multiple matches.
        for line in revision.lines.reversed() where shown.contains(line.id) {
            if let parent = line.parent { shown.insert(parent) }
        }
        let quoted = ElementText.clean(words)
        var text = [
            "\(header(revision)) Matches for \"\(quoted)\" with surrounding elements:"
        ]
        for line in revision.lines {
            if let parent = line.parent, matched.contains(parent) { shown.insert(line.id) }
            if shown.contains(line.id) {
                text.append(String(repeating: "\t", count: line.depth) + "\(line.id) \(line.text)")
            }
        }
        let more = matches.count > limit ? " Showing the first \(limit); add words to narrow it." : ""
        text.append("\(count(matches.count)) of \(count(revision.lines.count)) elements match.\(more)")
        return (text.joined(separator: "\n"), shown)
    }

    /// The lines that have every word, in any order or case, in tree order.
    public static func matching(_ words: String, in revision: Revision) -> [Revision.Line] {
        let terms = words.lowercased().split(separator: " ").map(String.init)
        return revision.lines.filter { line in
            let text = line.text.lowercased()
            return terms.allSatisfy { text.contains($0) }
        }
    }

    /// `1,212`, as agents read counts in prose.
    static func count(_ value: Int) -> String {
        let digits = Array(String(value))
        var text = ""
        for (index, digit) in digits.enumerated() {
            if index > 0 && (digits.count - index) % 3 == 0 { text.append(",") }
            text.append(digit)
        }
        return text
    }
}
