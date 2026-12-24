// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Wire

/// Each input as one engine tool call. Pixel input goes to `pixels`, the window the latest
/// screenshot showed; element input carries its own window in the locator. An app with no window
/// open is named by its pid alone, which the engine reads as "this app's menu bar".
enum EngineInputs {
    /// A session as the engine names it. Patch 0068 draws only what comes before the last `#`, and
    /// takes the cursor's colour from it, so the name shows and the ID tells sessions apart. The
    /// name travels with every call, so a cursor wears it even after the engine restarted.
    static func sessionName(_ session: EngineSession) -> String {
        "\(session.nameTag)#\(session.id.uuidString)"
    }

    static func call(
        for input: EngineInput, to destination: Destination, pixels: Window?
    ) -> (String, [String: JSONValue]) {
        let target = Self.target(destination)
        // The host sends pixel input only to a window, which then has its picture's window.
        let pixelTarget = pixels.map { Self.target(.window($0)) } ?? target
        switch input {
        case .press(let locator, let action):
            return ("click", ["element_token": .string(locator.rawValue), "action": .string(actionName(action))])
        case .clickElement(let locator, let click):
            if !click.modifiers.isEmpty || click.button == .middle || (click.button == .right && click.count > 1) {
                // The engine's own click: a modified one it refuses in the background (needs_front).
                var arguments: [String: JSONValue] = [
                    "element_token": .string(locator.rawValue),
                    "button": .string(click.button.rawValue), "count": .number(Double(click.count)),
                ]
                if !click.modifiers.isEmpty { arguments["modifier"] = modifiers(click.modifiers) }
                return ("click", arguments)
            }
            if click.button == .right { return ("right_click", ["element_token": .string(locator.rawValue)]) }
            if click.count == 2 { return ("double_click", ["element_token": .string(locator.rawValue)]) }
            return ("click", ["element_token": .string(locator.rawValue)])
        case .clickPoint(let point, let click):
            var arguments = pixelTarget.merging(
                [
                    "x": .number(point.x), "y": .number(point.y), "button": .string(click.button.rawValue),
                    "count": .number(Double(click.count)),
                ]) { ours, _ in ours }
            if !click.modifiers.isEmpty { arguments["modifier"] = modifiers(click.modifiers) }
            return ("click", arguments)
        case .setValue(let locator, let value):
            return ("set_value", ["element_token": .string(locator.rawValue), "value": .string(value)])
        case .type(let text):
            return ("type_text", target.merging(["text": .string(text)]) { ours, _ in ours })
        case .typeAt(let locator, let text):
            return ("type_text", ["element_token": .string(locator.rawValue), "text": .string(text)])
        case .insert(let text):
            // Accessibility's insert at the caret and nothing else: no key press and no change of
            // key window, so neither the person's keyboard nor their clipboard is involved.
            return (
                "type_text", target.merging(["text": .string(text), "insert_only": .bool(true)]) { ours, _ in ours }
            )
        case .key(let chord):
            return key(chord, target: target)
        case .keyAt(let locator, let chord):
            return key(chord, target: ["element_token": .string(locator.rawValue)])
        case .scroll(let scrollTarget, let direction, let pages):
            var arguments: [String: JSONValue] = [
                "direction": .string(direction.rawValue),
                "amount": .number(Double(pages * Limits.scrollNotchesPerPage)),
            ]
            switch scrollTarget {
            case .element(let locator): arguments["element_token"] = .string(locator.rawValue)
            case .point(let point):
                arguments.merge(
                    pixelTarget.merging(["x": .number(point.x), "y": .number(point.y)]) { ours, _ in ours }
                ) {
                    ours, _ in ours
                }
            }
            return ("scroll", arguments)
        case .drag(let from, let to):
            return (
                "drag",
                pixelTarget.merging([
                    "duration_ms": .number(Timing.dragPathMilliseconds),
                    "from_x": .number(from.x), "from_y": .number(from.y), "to_x": .number(to.x), "to_y": .number(to.y),
                ]) { ours, _ in ours }
            )
        case .select(let locator, let text, let selection):
            let cursor =
                switch selection.placement {
                case .text: "select"
                case .before: "before"
                case .after: "after"
                }
            var arguments: [String: JSONValue] = [
                "element_token": .string(locator.rawValue), "text": .string(text), "cursor": .string(cursor),
            ]
            if let prefix = selection.prefix { arguments["prefix"] = .string(prefix) }
            if let suffix = selection.suffix { arguments["suffix"] = .string(suffix) }
            return ("select_text", arguments)
        case .menu(let path):
            return ("invoke_menu", target.merging(["path": .array(path.map(JSONValue.string))]) { ours, _ in ours })
        }
    }

    private static func key(_ chord: KeyChord, target: [String: JSONValue]) -> (String, [String: JSONValue]) {
        if chord.modifiers.isEmpty {
            return ("press_key", target.merging(["key": .string(keyName(chord.key))]) { ours, _ in ours })
        }
        let keys = chord.modifiers.map(modifierName) + [keyName(chord.key)]
        return ("hotkey", target.merging(["keys": .array(keys.map(JSONValue.string))]) { ours, _ in ours })
    }

    /// These tools decide delivery and value read-back before the report. The host waits for
    /// AX quiet and reads the result. Element clicks still need menu and web-effect verification.
    static func skipsWindowReport(_ input: EngineInput) -> Bool {
        switch input {
        case .setValue, .type, .typeAt, .insert, .key, .keyAt: true
        default: false
        }
    }

    static func target(_ destination: Destination) -> [String: JSONValue] {
        switch destination {
        case .window(let window):
            ["pid": .number(Double(window.pid)), "window_id": .number(Double(window.number))]
        case .app(let pid):
            ["pid": .number(Double(pid))]
        }
    }

    /// The engine's names for the standard accessibility actions; anything else (an app's own
    /// action) goes by the name the element published.
    static func actionName(_ action: String) -> String {
        let names = [
            "AXPress": "press", "AXShowMenu": "show_menu", "AXPick": "pick", "AXConfirm": "confirm",
            "AXCancel": "cancel", "AXOpen": "open", "AXShowAlternateUI": "show_alternate_ui",
            "AXShowDefaultUI": "show_default_ui",
        ]
        return names[action] ?? action
    }

    static func keyName(_ key: Key) -> String {
        switch key {
        case .character(let character): String(character)
        case .modifier(let modifier): modifierName(modifier)
        case .named(let named):
            switch named {
            case .pageUp: "pageup"
            case .pageDown: "pagedown"
            default: named.rawValue
            }
        }
    }

    static func modifierName(_ modifier: KeyModifier) -> String {
        switch modifier {
        case .command: "cmd"
        case .control: "ctrl"
        case .option: "option"
        case .shift: "shift"
        }
    }

    private static func modifiers(_ modifiers: [KeyModifier]) -> JSONValue {
        .array(modifiers.map { .string(modifierName($0)) })
    }
}
