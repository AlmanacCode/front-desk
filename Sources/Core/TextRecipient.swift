// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// An uncertain typing receipt must be checked against the field the input was meant for.
/// The app can move focus to another editable field while handling the input.
struct TextRecipient {
    private let id: ElementID
    private let value: String

    init?(in revision: Revision, target: ElementID?, focus: FocusReading) {
        let id: ElementID?
        if let target {
            id = target
        } else if let node = revision.firstElement(where: { $0.element.focused }) {
            id = node.id
        } else {
            id = Self.uniqueFocus(in: revision, focus: focus)
        }
        guard let id, let value = Self.value(of: id, in: revision, focus: focus) else { return nil }
        self.id = id
        self.value = value
    }

    func confirms(_ text: String, in revision: Revision, focus: FocusReading) -> Bool {
        guard !text.isEmpty, let new = Self.value(of: id, in: revision, focus: focus) else { return false }
        guard new != value, new.contains(text) else { return false }
        if !value.contains(text) { return true }

        // When the text was already present, a change elsewhere proves nothing. Find an
        // occurrence whose surrounding prefix and suffix could survive one replacement.
        let length = text.count
        let retained = new.count - length
        guard retained >= 0, retained <= value.count else { return false }
        func shared<S: Sequence>(_ lhs: S, _ rhs: S) -> Int where S.Element == Character {
            var count = 0
            for (left, right) in zip(lhs, rhs) {
                if left != right { break }
                count += 1
            }
            return count
        }
        let prefix = shared(value, new)
        let suffix = shared(value.reversed(), new.reversed())
        let first = max(0, retained - suffix)
        let last = min(retained, prefix)
        guard first <= last else { return false }
        let start = new.index(new.startIndex, offsetBy: first)
        let end = new.index(start, offsetBy: last - first + length)
        return new[start..<end].contains(text)
    }

    private static func value(of id: ElementID, in revision: Revision, focus: FocusReading) -> String? {
        guard let field = revision.element(id)?.element,
            ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"].contains(field.role)
        else { return nil }
        if let value = field.value { return value }
        return uniqueFocus(in: revision, focus: focus) == id ? focus.value : nil
    }

    private static func uniqueFocus(in revision: Revision, focus: FocusReading) -> ElementID? {
        guard let focused = focus.focused else { return nil }
        var match: ElementID?
        let duplicate = revision.firstElement { node in
            guard node.element.role == focused.role, node.element.frame == focused.frame else { return false }
            if match != nil { return true }
            match = node.id
            return false
        }
        return duplicate == nil ? match : nil
    }
}
