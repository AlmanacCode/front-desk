// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// One key press with the modifiers held for it: `super+s`, `Return`, `ctrl+shift+Tab`. The CLI
/// parses xdotool's key names into this form, so the host never sees a spelling.
public struct KeyChord: Sendable, Equatable, Codable, CustomStringConvertible {
    /// In a fixed order (command, control, option, shift), each at most once.
    public let modifiers: [KeyModifier]
    public let key: Key

    public init(modifiers: [KeyModifier] = [], key: Key) {
        self.modifiers = KeyModifier.allCases.filter(modifiers.contains)
        self.key = key
    }

    public var description: String {
        (modifiers.map(\.rawValue) + [key.description]).joined(separator: "+")
    }
}

public enum KeyModifier: String, Sendable, Codable, CaseIterable {
    case command
    case control
    case option
    case shift
}

/// A key on a Mac keyboard with the US layout. Shifted characters (`A`, `+`, `?`) are written as
/// their key plus `shift`, the way the keyboard produces them.
public enum Key: Sendable, Equatable, Codable, CustomStringConvertible {
    /// A key that types one character without shift: `a`–`z`, `0`–`9`, or one of `` -=[]\;',./` ``.
    case character(Character)
    case named(NamedKey)
    /// A modifier pressed on its own.
    case modifier(KeyModifier)

    public var description: String {
        switch self {
        case .character(let character): String(character)
        case .named(let key): key.rawValue
        case .modifier(let modifier): modifier.rawValue
        }
    }

    /// The characters `.character` may hold.
    public static let typingCharacters: Set<Character> = Set("abcdefghijklmnopqrstuvwxyz0123456789-=[]\\;',./`")

    private enum CodingKeys: String, CodingKey {
        case character, named, modifier
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let text = try container.decodeIfPresent(String.self, forKey: .character), let character = text.first,
            text.count == 1, Self.typingCharacters.contains(character)
        {
            self = .character(character)
        } else if let named = try container.decodeIfPresent(NamedKey.self, forKey: .named) {
            self = .named(named)
        } else {
            self = .modifier(try container.decode(KeyModifier.self, forKey: .modifier))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .character(let character): try container.encode(String(character), forKey: .character)
        case .named(let key): try container.encode(key, forKey: .named)
        case .modifier(let modifier): try container.encode(modifier, forKey: .modifier)
        }
    }
}

public enum NamedKey: String, Sendable, Codable, CaseIterable {
    case `return`
    case tab
    case space
    /// The key labelled delete on a Mac: removes the character before the insertion point.
    case backspace
    /// Fn-delete: removes the character after the insertion point.
    case forwardDelete = "forward_delete"
    case escape
    case home
    case end
    case pageUp = "page_up"
    case pageDown = "page_down"
    case left
    case right
    case up
    case down
    case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12
}
