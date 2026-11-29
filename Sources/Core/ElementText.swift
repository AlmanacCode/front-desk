// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation

/// The one-line view of an element. The structured view also carries its native identifier.
public enum ElementText {
    public static func line(_ element: Element, cut: (String) -> String = { $0 }) -> String {
        let role = roleWord(element)
        let states = states(element)
        let heading = states.isEmpty ? role : "\(role) (\(states.joined(separator: ", ")))"
        let details = detail(element, cut: cut)
        return details.isEmpty ? heading : "\(heading) \(details)"
    }

    static func roleWord(_ element: Element) -> String {
        let description = element.roleDescription?.trimmingCharacters(in: .whitespacesAndNewlines)
        return description.flatMap { $0.isEmpty ? nil : clean($0) } ?? "element"
    }

    static func states(_ element: Element) -> [String] {
        var states: [String] = []
        if element.enabled == false { states.append("disabled") }
        if element.settable == true {
            let type = element.valueType ?? .string
            states.append(type == .string ? "settable" : "settable as \(type.rawValue)")
        }
        if let expanded = element.expanded { states.append(expanded ? "expanded" : "collapsed") }
        if let selected = element.selected { states.append(selected ? "selected" : "selectable") }
        return states
    }

    static func detail(_ element: Element, cut: (String) -> String) -> String {
        let fields: [(label: String, value: String?)] = [
            ("Value", element.value),
            ("Placeholder", element.placeholder),
            ("Description", element.description),
            ("Help", element.help),
            ("Details", element.valueDescription),
            ("URL", element.url.map(shortenedURL)),
        ]
        var parts: [String] = []
        var shown: Set<String> = []
        if let title = element.title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(clean(title))
            shown.insert(title)
        }
        for (label, value) in fields {
            guard let value, !value.isEmpty else { continue }
            let editableValue = label == "Value" && element.settable == true
            guard editableValue || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            guard shown.insert(value).inserted else { continue }
            let escaped = clean(value)
            parts.append("\(label): \(label == "Value" ? cut(escaped) : escaped)")
        }
        let actions = secondaryActions(element)
        if !actions.isEmpty { parts.append("Secondary Actions: " + actions.map(clean).joined(separator: ", ")) }
        return parts.joined(separator: ", ")
    }

    /// The element's actions other than its primary ones, by display name. A click already presses
    /// (`AXPress`), and `--right` already shows the menu (`AXShowMenu`).
    public static func secondaryActions(_ element: Element) -> [String] {
        var names: [String] = []
        for action in element.actions where !primaryActions.contains(action) {
            let name = actionName(action)
            if !name.isEmpty && !names.contains(name) { names.append(name) }
        }
        return names
    }

    /// The raw action behind a display name, matched without regard to case.
    public static func action(named name: String, on element: Element) -> String? {
        let wanted = name.trimmingCharacters(in: .whitespaces).lowercased()
        return element.actions.first { !primaryActions.contains($0) && actionName($0).lowercased() == wanted }
    }

    /// `AXShowAlternateUI` → "Show Alternate UI", `AXScrollToVisible` → "Scroll To Visible". An
    /// app-defined action already has a readable name.
    static func actionName(_ action: String) -> String {
        guard action.hasPrefix("AX") else { return action }
        if let known = actionNames[action] { return known }
        var words: [String] = []
        var word = ""
        let letters = Array(action.dropFirst(2))
        for (index, letter) in letters.enumerated() {
            let startsWord =
                letter.isUppercase
                && (index > 0
                    && (letters[index - 1].isLowercase
                        || (index + 1 < letters.count && letters[index + 1].isLowercase)))
            if startsWord && !word.isEmpty {
                words.append(word)
                word = ""
            }
            word.append(letter)
        }
        if !word.isEmpty { words.append(word) }
        return words.joined(separator: " ")
    }

    private static let primaryActions: Set<String> = ["AXPress", "AXShowMenu"]

    private static let actionNames: [String: String] = [
        "AXShowAlternateUI": "Show Alternate UI", "AXShowDefaultUI": "Show Default UI",
    ]

    /// Drops the scheme, `www.`, the query and the fragment: the part of a link an agent needs.
    static func shortenedURL(_ url: String) -> String {
        var text = url
        for scheme in ["https://", "http://"] where text.hasPrefix(scheme) {
            text.removeFirst(scheme.count)
        }
        if text.hasPrefix("www.") { text.removeFirst(4) }
        if let end = text.firstIndex(where: { $0 == "?" || $0 == "#" }) { text = String(text[..<end]) }
        return text
    }

    /// Escapes what would break a line (`\n`, `\r`, `\t`, `\`) and neutralises instruction tags.
    public static func clean(_ text: String) -> String {
        // Ordinary labels in any language can pass through without rebuilding the string.
        let needsEscaping = text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0...0x1F, 0x3C, 0x5C, 0x7F...0x9F, 0x2028...0x202E, 0x2066...0x2069, 0xFF1C: true
            default: false
            }
        }
        guard needsEscaping else { return text }
        var escaped = ""
        escaped.reserveCapacity(text.utf8.count)
        // Neutralised first, so a tag split by a line break or a tab is caught before escaping hides it.
        let safe = AppInstructions.neutralise(text)
        let normalised = safe.utf8.contains(0x0D) ? safe.replacingOccurrences(of: "\r\n", with: "\n") : safe
        for character in normalised.unicodeScalars {
            switch character {
            case "\\": escaped += "\\\\"
            case "\n", "\u{2028}", "\u{2029}": escaped += "\\n"
            case "\r": escaped += "\\r"
            case "\t": escaped += "\\t"
            case "\u{0}"..."\u{1F}", "\u{7F}"..."\u{9F}", "\u{202A}"..."\u{202E}", "\u{2066}"..."\u{2069}":
                escaped += "\\u{\(String(character.value, radix: 16))}"
            default: escaped.unicodeScalars.append(character)
            }
        }
        return escaped
    }
}
