// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

extension Command {
    /// The line an agent would type for this command. Code mode builds commands from JavaScript
    /// calls, and lists the actions that ran in this form, so a list from `computer js` reads like
    /// a batch the agent could send. The CLI's parser reads every such line back to the same command.
    public var line: String {
        switch self {
        case .app(let name): "app \(name)"
        case .apps: "apps"
        case .open(let url): "open \(url)"
        case .window(let title): "window \(title)"
        case .state(let full, let screenshot): "state" + (full ? " --full" : "") + (screenshot ? " --screenshot" : "")
        case .find(let words): "find \(words)"
        case .screenshot(let file): "screenshot" + (file.map { " --out \($0)" } ?? String())
        case .click(let target, let options): "click \(Self.word(target))" + Self.options(options)
        case .set(let id, let text): "set \(id) \(Self.escaped(text))"
        case .type(let text): "type \(Self.escaped(text))"
        case .paste(let text): "paste \(Self.escaped(text))"
        case .key(let chords): "key " + chords.map(Self.name).joined(separator: " ")
        case .scroll(let target, let direction, let pages):
            "scroll \(Self.word(target)) \(direction.rawValue)" + (pages == 1 ? "" : " \(pages)")
        case .drag(let from, let to): "drag \(from) \(to)"
        case .select(let id, let text, let selection):
            "select \(id) \(Self.escaped(text))"
                + (selection.prefix.map { " --prefix \(Self.escaped($0))" } ?? String())
                + (selection.suffix.map { " --suffix \(Self.escaped($0))" } ?? String())
                + (selection.placement == .text ? "" : " --\(selection.placement.rawValue)")
        case .action(let id, let name): "action \(id) \(name)"
        case .menu(let path): "menu " + path.joined(separator: " > ")
        case .wait(let ask, let seconds):
            "wait" + (ask.map { " \($0)" } ?? String()) + (seconds.map { " --for \($0)s" } ?? String())
        case .ask(let reason, let untilGone, let words):
            "ask \(reason.rawValue)" + (untilGone.map { " --until-gone \($0)" } ?? String()) + " \(Self.escaped(words))"
        }
    }

    private static func word(_ target: Target) -> String {
        switch target {
        case .element(let id): id.description
        case .point(let point): point.description
        }
    }

    private static func options(_ click: Click) -> String {
        var text =
            switch click.button {
            case .left: String()
            case .right: " --right"
            case .middle: " --middle"
            }
        if click.count == 2 { text += " --double" }
        if click.count > 2 { text += " --count \(click.count)" }
        if !click.modifiers.isEmpty { text += " --with " + click.modifiers.map(modifierName).joined(separator: "+") }
        return text
    }

    /// A text argument as a line carries it: a line break, a tab and a backslash as their escapes.
    static func escaped(_ text: String) -> String {
        var escaped = ""
        for character in text {
            switch character {
            case "\\": escaped += "\\\\"
            case "\n": escaped += "\\n"
            case "\t": escaped += "\\t"
            default: escaped.append(character)
            }
        }
        return escaped
    }

    /// The xdotool name of a chord: `super+s`, `ctrl+shift+Tab`, `Return`.
    static func name(_ chord: KeyChord) -> String {
        (chord.modifiers.map(modifierName) + [keyName(chord.key)]).joined(separator: "+")
    }

    private static func modifierName(_ modifier: KeyModifier) -> String {
        switch modifier {
        case .command: "super"
        case .control: "ctrl"
        case .option: "alt"
        case .shift: "shift"
        }
    }

    private static func keyName(_ key: Key) -> String {
        switch key {
        case .character(let character): String(character)
        case .modifier(let modifier): modifierName(modifier)
        case .named(let named):
            switch named {
            case .return: "Return"
            case .tab: "Tab"
            case .space: "space"
            case .backspace: "BackSpace"
            case .forwardDelete: "Delete"
            case .escape: "Escape"
            case .home: "Home"
            case .end: "End"
            case .pageUp: "Page_Up"
            case .pageDown: "Page_Down"
            case .left: "Left"
            case .right: "Right"
            case .up: "Up"
            case .down: "Down"
            default: named.rawValue.uppercased()
            }
        }
    }
}
