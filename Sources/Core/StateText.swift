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
        /// The compact output can combine passive rows that input checks still compare individually.
        let previewTexts: [ElementID: String]?
        let more: [ElementID: Int]
        let parents: [ElementID: ElementID]

        public init(_ revision: Revision, focused: ElementID? = nil) {
            self.init(revision, focused: focused, view: nil)
        }

        init(_ revision: Revision, focused: ElementID? = nil, view: WindowText?) {
            texts = Dictionary(revision.lines.map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
            title = revision.window.title
            addresses = revision.addresses
            frame = ChangeCheck.frame(of: revision)
            self.focused = focused
            previewTexts = view.map {
                Dictionary($0.lines.map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
            }
            more = view?.more ?? [:]
            parents = Dictionary(
                uniqueKeysWithValues: revision.lines.compactMap { line in
                    line.parent.map { (line.id, $0) }
                })
        }
    }

    public static func header(_ revision: Revision) -> String {
        "Window \"\(ElementText.clean(revision.window.title))\" in \(ElementText.clean(revision.appName))."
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

    /// Said after the call sent input to an app that had no window: a New command may still be
    /// opening one, and telling the agent to open one would make it run New again.
    public static func noWindowYet(app: String) -> String {
        let app = ElementText.clean(app)
        return "App: \(app). \(app) shows no window yet after your input. Run `computer state` to look again "
            + "before you repeat it: a second New would open a second window."
    }

    public static func noWindow(app: String) -> String {
        let app = ElementText.clean(app)
        return "App: \(app). \(app) has no open window. Open one from its menu bar with `computer menu File > New` "
            + "(the item may be New Window, New Note or New Document)."
    }

    /// Said before a hidden app's window: it reads as usual and its elements take their own
    /// actions, but nothing that would show it runs.
    public static func hidden(app: String) -> String {
        let app = ElementText.clean(app)
        return "\(app) is hidden. Read it and use element IDs (click, set, select, action); typing, keys, menus and "
            + "clicks at a point would have to show it, which only the user does."
    }

    public static func full(_ revision: Revision) -> [String] {
        full(revision.lines)
    }

    static func full(_ lines: [Revision.Line]) -> [String] {
        lines.map { String(repeating: "\t", count: $0.depth) + "\($0.id) \($0.text)" }
    }

    /// What changed since `baseline`, or nil when listing it would take as many lines as the full
    /// tree, which is then printed instead. `~` marks a changed element, `+` an added one with its
    /// subtree; removed elements are summarised by ID, listing only IDs the agent has seen.
    public static func diff(_ revision: Revision, since baseline: Baseline, seen: Set<ElementID>) -> Diff? {
        diff(revision, since: baseline, seen: seen, view: nil)
    }

    static func diff(
        _ revision: Revision, since baseline: Baseline, seen: Set<ElementID>, view: WindowText?
    ) -> Diff? {
        let displayed = view?.lines ?? revision.lines
        let previous = view == nil ? baseline.texts : baseline.previewTexts ?? baseline.texts
        var lines: [String] = []
        for line in displayed {
            let indent = String(repeating: "\t", count: line.depth)
            if let old = previous[line.id] {
                if old != line.text { lines.append("~\(indent)\(line.id) \(line.text)") }
            } else {
                lines.append("+\(indent)\(line.id) \(line.text)")
            }
        }
        let current = revision.ids
        let removed = baseline.texts.keys.filter { id in
            guard !current.contains(id), seen.contains(id) else { return false }
            // A missing child of a previewed list may still be present in the app.
            var ancestor = baseline.parents[id]
            while let parent = ancestor, !revision.prunedLists.isEmpty {
                if revision.prunedLists.contains(parent) { return false }
                ancestor = baseline.parents[parent]
            }
            return true
        }
        if lines.isEmpty && removed.isEmpty { return Diff(lines: [], removed: []) }
        guard lines.count + (removed.isEmpty ? 0 : 1) < displayed.count else { return nil }
        return Diff(lines: lines, removed: removed.sorted())
    }

    public struct Diff: Sendable, Equatable {
        public let lines: [String]
        public let removed: [ElementID]

        public var isEmpty: Bool { lines.isEmpty && removed.isEmpty }

        public func text(for revision: Revision) -> String {
            let title = ElementText.clean(revision.window.title)
            if isEmpty { return "No changes in window \"\(title)\"." }
            var text = ["Updates in window \"\(title)\" (~ changed, + added)."]
            if !removed.isEmpty { text.append("Removed IDs: \(ElementID.ranges(removed))") }
            return (text + lines).joined(separator: "\n")
        }
    }

    /// Focus identifies the receiver for keys. Selection can refer to a different part of the window.
    public static func trailer(_ revision: Revision, focus: FocusReading) -> String? {
        var parts: [String] = []
        if let id = focusedElement(in: revision, focus: focus), let line = revision.lines.first(where: { $0.id == id })
        {
            parts.append("Focus: \(line.id) \(line.text)")
        }

        if let text = focus.selectedText, !text.isEmpty {
            parts.append(
                "Text selection:\n```\n\(AppInstructions.neutralise(PrivateText.redact(text)))\n```\n\n\(selectionNote)"
            )
        } else {
            let selected = Set(focus.selected.compactMap { match($0.role, $0.frame, in: revision) })
            let lines = revision.lines.filter { selected.contains($0.id) }
            if !lines.isEmpty {
                let items = lines.map { "\($0.id) \($0.text)" }.joined(separator: "\n")
                parts.append("Selected elements:\n\(items)\n\n\(selectionNote)")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    static func focusedElement(in revision: Revision, focus: FocusReading) -> ElementID? {
        revision.lines.first { revision.element($0.id)?.element.focused == true }?.id
            ?? focus.focused.flatMap { match($0.role, $0.frame, in: revision) }
    }

    static let selectionNote = "Use the request to decide whether it refers to this selection."

    /// The element with this role and frame: how a focus the host read itself finds its line.
    private static func match(_ role: String, _ frame: Rect, in revision: Revision) -> ElementID? {
        revision.lines.first { line in
            guard let element = revision.element(line.id)?.element else { return false }
            return element.role == role && element.frame == frame
        }?.id
    }

    /// `find`: every element whose line has all the words, in any order or case, with its parents
    /// and children, in tree order, up to `limit` matches.
    public static func find(_ words: String, in revision: Revision, limit: Int) -> (text: String, shown: Set<ElementID>)
    {
        let matches = matching(words, in: revision)
        let byID = Dictionary(revision.lines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var shown: Set<ElementID> = []
        for match in matches.prefix(limit) {
            shown.insert(match.id)
            var parent = match.parent
            while let id = parent {
                shown.insert(id)
                parent = byID[id]?.parent
            }
            for line in revision.lines where line.parent == match.id { shown.insert(line.id) }
        }
        let quoted = ElementText.clean(words)
        var text = [
            "\(header(revision)) Matches for \"\(quoted)\" with surrounding elements:"
        ]
        text += revision.lines.filter { shown.contains($0.id) }.map {
            String(repeating: "\t", count: $0.depth) + "\($0.id) \($0.text)"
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

extension Revision {
    /// A page can have its own tab widgets, including a selected tab. They
    /// never identify a browser window or count toward the tab strip.
    var nativeTabs: [ElementID: Bool] {
        var tabs: [ElementID: Bool] = [:]
        func collect(_ nodes: [Revision.Rendered]) {
            for node in nodes where node.element.role != "AXWebArea" {
                if node.element.role == "AXTab" || ElementText.roleWord(node.element) == "tab" {
                    tabs[node.id] = node.element.selected == true
                }
                collect(node.children)
            }
        }
        collect(roots)
        return tabs
    }
}

extension StateText {
    /// Chrome can put the entire tab strip after a long page. Keep a small
    /// part of the same text budget for omitted tabs, selected ones first.
    static func omittedTabs(in revision: Revision, after remaining: ArraySlice<Revision.Line>) -> [String] {
        guard !remaining.isEmpty else { return [] }
        let tabs = revision.nativeTabs
        var result: [String] = []
        var room = Limits.outputCharacters / 10
        for selected in [true, false] {
            for line in remaining where tabs[line.id] == selected {
                let row = "\(line.id) \(line.text)"
                guard row.count + 1 <= room else { continue }
                result.append(row)
                room -= row.count + 1
            }
        }
        return result
    }
}
