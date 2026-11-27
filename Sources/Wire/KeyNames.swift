// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// xdotool-style key syntax: chords like `super+c` and
/// `ctrl+shift+Tab`, keysym names like `Return`, `Page_Down` and `KP_0`, and several chords in one
/// command separated by spaces, pressed in turn. `cmd` and `option` also work, for models used to
/// macOS's words. Shared by the CLI and code mode's runner, so `key` takes the same names in both.
public enum KeyNames {
    /// Parses `ctrl+shift+Tab Return` into two chords, or says which name it does not know.
    public static func parse(_ text: String) -> Result<[KeyChord], KeyNameError> {
        let words = text.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard !words.isEmpty else { return .failure(.empty) }
        var chords: [KeyChord] = []
        for word in words {
            switch chord(word) {
            case .success(let chord): chords.append(chord)
            case .failure(let error): return .failure(error)
            }
        }
        return .success(chords)
    }

    public static func chord(_ word: String) -> Result<KeyChord, KeyNameError> {
        // "+" alone is the plus key; otherwise "+" joins the parts of a chord.
        let parts = word == "+" ? ["+"] : word.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        guard !parts.contains(where: \.isEmpty) else { return .failure(.unknown(word)) }
        var modifiers: [KeyModifier] = []
        for part in parts.dropLast() {
            guard let modifier = modifier(part) else { return .failure(.notAModifier(part, in: word)) }
            modifiers.append(modifier)
        }
        let last = parts[parts.count - 1]
        if let alone = modifier(last) {
            return .success(KeyChord(modifiers: modifiers, key: .modifier(alone)))
        }
        guard let (key, shifted) = key(last) else { return .failure(.unknown(last)) }
        return .success(KeyChord(modifiers: shifted ? modifiers + [.shift] : modifiers, key: key))
    }

    public static func modifier(_ name: String) -> KeyModifier? {
        modifierNames[name.lowercased()]
    }

    /// The key a keysym presses on a US keyboard, and whether shift produces it.
    static func key(_ name: String) -> (Key, shifted: Bool)? {
        if name.count == 1, let character = name.first {
            if Key.typingCharacters.contains(character) { return (.character(character), false) }
            let lowered = Character(character.lowercased())
            if character.isUppercase, Key.typingCharacters.contains(lowered) { return (.character(lowered), true) }
            if let base = shiftedCharacters[character] { return (.character(base), true) }
            return nil
        }
        let folded = name.lowercased()
        if let named = namedKeys[folded] { return (.named(named), false) }
        if let character = punctuation[folded] { return (.character(character), false) }
        if let character = shiftedPunctuation[folded], let base = shiftedCharacters[character] {
            return (.character(base), true)
        }
        if folded.hasPrefix("kp_"), let character = keypad[String(folded.dropFirst(3))] {
            // A Mac keypad key types the same character as the main row; apps that tell them
            // apart are rare enough that one key serves both.
            return key(String(character))
        }
        return nil
    }

    private static let modifierNames: [String: KeyModifier] = [
        "super": .command, "super_l": .command, "super_r": .command, "cmd": .command, "command": .command,
        "meta": .command, "meta_l": .command, "meta_r": .command,
        "ctrl": .control, "control": .control, "control_l": .control, "control_r": .control,
        "alt": .option, "alt_l": .option, "alt_r": .option, "option": .option, "opt": .option,
        "shift": .shift, "shift_l": .shift, "shift_r": .shift,
    ]

    private static let namedKeys: [String: NamedKey] = {
        var keys: [String: NamedKey] = [
            "return": .return, "enter": .return, "kp_enter": .return, "tab": .tab, "space": .space,
            "backspace": .backspace, "delete": .forwardDelete, "escape": .escape, "esc": .escape,
            "home": .home, "end": .end, "page_up": .pageUp, "prior": .pageUp, "pageup": .pageUp,
            "page_down": .pageDown, "next": .pageDown, "pagedown": .pageDown,
            "left": .left, "right": .right, "up": .up, "down": .down,
        ]
        for number in 1...12 {
            keys["f\(number)"] = NamedKey(rawValue: "f\(number)")
        }
        return keys
    }()

    private static let punctuation: [String: Character] = [
        "minus": "-", "equal": "=", "bracketleft": "[", "bracketright": "]", "backslash": "\\",
        "semicolon": ";", "apostrophe": "'", "comma": ",", "period": ".", "slash": "/", "grave": "`",
    ]

    private static let shiftedPunctuation: [String: Character] = [
        "exclam": "!", "at": "@", "numbersign": "#", "dollar": "$", "percent": "%", "asciicircum": "^",
        "ampersand": "&", "asterisk": "*", "parenleft": "(", "parenright": ")", "underscore": "_", "plus": "+",
        "braceleft": "{", "braceright": "}", "bar": "|", "colon": ":", "quotedbl": "\"", "less": "<",
        "greater": ">", "question": "?", "asciitilde": "~",
    ]

    /// The unshifted key that types each shifted character on a US keyboard.
    private static let shiftedCharacters: [Character: Character] = [
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
        "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/",
        "~": "`",
    ]

    private static let keypad: [String: Character] = [
        "0": "0", "1": "1", "2": "2", "3": "3", "4": "4", "5": "5", "6": "6", "7": "7", "8": "8", "9": "9",
        "add": "+", "subtract": "-", "multiply": "*", "divide": "/", "decimal": ".", "equal": "=",
    ]
}

public enum KeyNameError: Error, Equatable {
    case empty
    case unknown(String)
    case notAModifier(String, in: String)

    public var detail: String {
        switch self {
        case .empty:
            "`key` needs a key, so nothing ran. Example: computer key super+s"
        case .unknown(let name):
            "Unknown key “\(name)”, so nothing ran. Use xdotool names: Return, Tab, Escape, BackSpace, "
                + "Page_Down, Up, F5, a, super+c, ctrl+shift+Tab."
        case .notAModifier(let name, let chord):
            "“\(name)” in “\(chord)” is not a modifier, so nothing ran. Modifiers are super (cmd), ctrl, "
                + "alt (option) and shift, and come before the key: ctrl+shift+Tab."
        }
    }
}
