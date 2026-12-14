// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// Turns one call from code into the operation the host runs: the same `Command` a command line
/// parses to, so code and commands behave alike. Arguments arrive as JSON (`undefined` as null).
/// A wrong argument is `invalid_command`, thrown into the code before anything reaches the host,
/// with the JavaScript form in its detail.
enum ScriptArguments {
    static func operation(
        _ method: String, on app: ScriptApp?, _ arguments: [JSONValue]
    ) -> Result<
        ScriptOperation, Problem
    > {
        let parsed = Parsed(method: method, arguments: arguments)
        if app == nil {
            if method.hasPrefix("browser.") {
                return browserOperation(method, arguments)
            }
            switch method {
            case "pdf":
                return parsed.options(0, ["pages", "rotations", "export", "scan", "ifMatch"]).flatMap { options in
                    guard let request = PDFOptions(options) else {
                        return .failure(
                            invalid(
                                "Use computer.pdf({pages:[3,1], export:true, rotations:[90,0]}). For OCR use {pages:[1],scan:true} alone. Export 1–100 pages with optional 90° turns, or pages:\"all\" unchanged. ifMatch takes a SHA-256 hash."
                            ))
                    }
                    return .success(.pdf(request))
                }
            case "app":
                return parsed.text(0, "a name such as \"TextEdit\"").flatMap { name in
                    parsed.options(1, ["emit"]).flatMap { _ in parsed.emit(1) }.map {
                        .command(command: .app(name: name), emit: $0)
                    }
                }
            case "apps": return .success(.apps)
            case "listApps":
                return parsed.options(0, ["emit"]).flatMap { _ in parsed.emit(0) }.map { _ in .apps }
            case "end": return .success(.end)
            default: return .failure(invalid("computer.\(method) is not a function of computer."))
            }
        }
        switch method {
        case "state", "getAXState": return state(parsed, codex: method == "getAXState")
        case "find": return parsed.text(0, "words such as \"Save\"").map { .find(words: $0) }
        case "waitFor": return parsed.text(0, "words such as \"Save\"").map { .waitFor(words: $0) }
        case "elements": return .success(.elements)
        case "tabStrip": return .success(.tabStrip)
        case "windows": return .success(.windows)
        case "windowHandles": return .success(.windowHandles)
        case "capture":
            return parsed.options(0, ["emit"]).flatMap { _ in parsed.emit(0) }.map { .capture(emit: $0) }
        case "screenshot", "getScreenshot":
            return parsed.options(0, ["emit"]).flatMap { _ in parsed.emit(0) }.map {
                .command(command: .screenshot(file: nil), emit: $0)
            }
        case "window":
            return parsed.text(0, "a window title").flatMap { title in
                parsed.emit(1).map { .command(command: .window(title: title), emit: $0) }
            }
        case "click": return click(parsed)
        case "set", "setValue":
            return parsed.element(0).flatMap { id in
                parsed.text(1, "the text to write").map { .command(command: .set(id: id, text: $0), emit: true) }
            }
        case "type":
            return parsed.text(0, "the text to type").map { .command(command: .type(text: $0), emit: true) }
        case "typeText", "pressKey":
            return keyboard(parsed)
        case "paste": return parsed.text(0, "the text to paste").map { .command(command: .paste(text: $0), emit: true) }
        case "key":
            return parsed.text(0, "keys such as \"super+s\"").flatMap { keys in
                KeyNames.parse(keys).map { .command(command: .key(chords: $0), emit: true) }.mapError {
                    invalid($0.detail)
                }
            }
        case "scroll": return scroll(parsed)
        case "drag":
            return parsed.point(0).flatMap { from in
                parsed.point(1).map { .command(command: .drag(from: from, to: $0), emit: true) }
            }
        case "select", "selectText": return select(parsed)
        case "action", "performSecondaryAction":
            return parsed.element(0).flatMap { id in
                parsed.text(1, "an action name from the element's actions").map {
                    .command(command: .action(id: id, name: $0), emit: true)
                }
            }
        case "menu": return menu(parsed)
        default: return .failure(invalid("app.\(method) is not a function of an app."))
        }
    }

    /// `setTimeout` and the like: code that waits is code that sleeps, and every call already waits
    /// for the app to settle.
    static func timer(_ arguments: [JSONValue]) -> Problem {
        let name = arguments.first?.stringValue ?? "setTimeout"
        let line = arguments.dropFirst().first?.numberValue.map { Int($0) }
        let place = line.map { $0 > 0 ? "at line \($0)" : "there" } ?? "there"
        return Problem(
            .scriptError,
            detail: "\(name) isn't available in computer js, so your code stopped \(place). Every call already "
                + "waits for the app to settle; remove the wait and run the rest.")
    }

    private static func state(_ parsed: Parsed, codex: Bool) -> Result<ScriptOperation, Problem> {
        parsed.options(0, ["full", "screenshot", "emit", "disableDiffing"]).flatMap { options in
            let full = options["full"]?.boolValue == true || (codex && options["disableDiffing"]?.boolValue == true)
            let screenshot = options["screenshot"]?.boolValue == true
            return parsed.emit(0).map { .command(command: .state(full: full, screenshot: screenshot), emit: $0) }
        }
    }

    private static func keyboard(_ parsed: Parsed) -> Result<ScriptOperation, Problem> {
        let type = parsed.method == "typeText"
        // Native apps take the text or key first. Also accept an element ID (or null for the
        // current focus) first, so a snippet can use the indexed form for either operation.
        let indexed = parsed.arguments.first == .null || parsed.arguments.first?.numberValue != nil
        let textIndex = indexed ? 1 : 0
        let targetIndex = indexed ? 0 : 1
        return parsed.text(textIndex, type ? "the text to type" : "keys such as \"super+s\"").flatMap { text in
            let command =
                type ? .success(Command.type(text: text)) : KeyNames.parse(text).map { Command.key(chords: $0) }
            return command.mapError { invalid($0.detail) }.flatMap { command in
                if !type {
                    let options = parsed.options(indexed ? 2 : 1, ["durationMs"])
                    if case .failure(let problem) = options { return .failure(problem) }
                    if case .success(let fields) = options, let problem = unsupportedHold(fields) {
                        return .failure(problem)
                    }
                }
                if indexed || type, parsed.value(targetIndex) != nil {
                    return parsed.element(targetIndex).map { .targeted(command: command, id: $0) }
                }
                return .success(.command(command: command, emit: true))
            }
        }
    }

    private static func unsupportedHold(_ options: [String: JSONValue]) -> Problem? {
        guard let value = options["durationMs"], value != .null, value != .number(0) else { return nil }
        return invalid("Front Desk does not hold a press for a duration. Omit durationMs and try a regular press.")
    }

    private static func click(_ parsed: Parsed) -> Result<ScriptOperation, Problem> {
        let target: Target
        switch parsed.target(0, points: true) {
        case .success(let value): target = value
        case .failure(let problem): return .failure(problem)
        }
        return parsed.options(1, ["mouseButton", "clickCount", "key", "durationMs"]).flatMap { options in
            if let problem = unsupportedHold(options) { return .failure(problem) }
            var button = Click.Button.left
            switch options["mouseButton"] {
            case nil, .null, .string("left"), .string("l"): break
            case .string("right"), .string("r"): button = .right
            case .string("middle"), .string("m"): button = .middle
            default: return .failure(invalid("mouseButton is left, right or middle, so nothing ran."))
            }
            var count = 1
            if let value = options["clickCount"], value != .null {
                guard let number = value.numberValue, [1, 2, 3].contains(number) else {
                    return .failure(invalid("clickCount is 1, 2 or 3, so nothing ran."))
                }
                count = Int(number)
            }
            if case .element = target, count > 2 {
                return .failure(
                    invalid(
                        "A triple click works only on [x, y], so nothing ran. Take a screenshot and click the "
                            + "element's position."))
            }
            var modifiers: [KeyModifier] = []
            if let value = options["key"], value != .null {
                guard let keys = value.stringValue else {
                    return .failure(invalid("key is modifiers such as \"super\" or \"super+shift\", so nothing ran."))
                }
                for name in keys.split(separator: "+").map(String.init) {
                    guard let modifier = KeyNames.modifier(name) else {
                        return .failure(
                            invalid("“\(name)” is not a modifier, so nothing ran. Use super, ctrl, alt or shift."))
                    }
                    modifiers.append(modifier)
                }
            }
            return .success(
                .command(
                    command: .click(target: target, options: Click(button: button, count: count, modifiers: modifiers)),
                    emit: true))
        }
    }

    private static func scroll(_ parsed: Parsed) -> Result<ScriptOperation, Problem> {
        parsed.target(0, points: true).flatMap { target in
            let word = parsed.value(1)?.stringValue?.lowercased()
            let short = ["u": "up", "d": "down", "l": "left", "r": "right"]
            guard let word, let direction = ScrollDirection(rawValue: short[word] ?? word) else {
                return .failure(
                    invalid("app.scroll takes a direction: \"up\", \"down\", \"left\" or \"right\", so nothing ran."))
            }
            var pages = 1
            if let value = parsed.value(2) {
                guard let number = value.numberValue, number == number.rounded(), (1...50).contains(number) else {
                    return .failure(invalid("Pages must be a whole number from 1 to 50, so nothing ran."))
                }
                pages = Int(number)
            }
            return .success(.command(command: .scroll(target: target, direction: direction, pages: pages), emit: true))
        }
    }

    private static func select(_ parsed: Parsed) -> Result<ScriptOperation, Problem> {
        parsed.element(0).flatMap { id in
            parsed.text(1, "the text to select").flatMap { text in
                parsed.options(2, ["prefix", "suffix", "selectionType"]).flatMap { options in
                    let placement: Selection.Placement
                    switch options["selectionType"] {
                    case nil, .null, .string("text"): placement = .text
                    case .string("cursor_before"): placement = .before
                    case .string("cursor_after"): placement = .after
                    default:
                        return .failure(
                            invalid("selectionType is \"text\", \"cursor_before\" or \"cursor_after\", so nothing ran.")
                        )
                    }
                    let selection = Selection(
                        placement: placement, prefix: options["prefix"]?.stringValue,
                        suffix: options["suffix"]?.stringValue)
                    return .success(.command(command: .select(id: id, text: text, selection: selection), emit: true))
                }
            }
        }
    }

    private static func menu(_ parsed: Parsed) -> Result<ScriptOperation, Problem> {
        let path: [String]
        switch parsed.value(0) {
        case .string(let text):
            path = text.split(separator: ">", omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
        case .array(let items):
            path = items.compactMap(\.stringValue)
            guard path.count == items.count else { return .failure(menuExample) }
        default: return .failure(menuExample)
        }
        guard !path.isEmpty, !path.contains(where: \.isEmpty) else { return .failure(menuExample) }
        return .success(.command(command: .menu(path: path), emit: true))
    }

    private static let menuExample = invalid(
        "app.menu takes the menu items from the menu bar down, so nothing ran. Example: app.menu(\"File > Save As…\")")

    static func invalid(_ detail: String) -> Problem {
        Problem(.invalidCommand, detail: detail)
    }

    /// One call's arguments, read by position.
    private struct Parsed {
        let method: String
        let arguments: [JSONValue]

        /// The argument at `index`; nil when it was left out or was `undefined` or `null`.
        func value(_ index: Int) -> JSONValue? {
            guard index < arguments.count, arguments[index] != .null else { return nil }
            return arguments[index]
        }

        /// A string, or a number written as text.
        func text(_ index: Int, _ what: String) -> Result<String, Problem> {
            switch value(index) {
            case .string(let text): return .success(text)
            case .number(let number):
                return .success(number == number.rounded() && abs(number) < 1e15 ? String(Int(number)) : String(number))
            default: return .failure(invalid("\(name) needs \(what) as argument \(index + 1), so nothing ran."))
            }
        }

        /// An element ID, or an element from `find` or `elements`.
        func element(_ index: Int) -> Result<ElementID, Problem> {
            if let id = elementID(value(index)) { return .success(id) }
            return .failure(
                invalid("\(name) needs an element ID or an element as argument \(index + 1), so nothing ran."))
        }

        /// An element, or `[x, y]` in the latest screenshot's pixels.
        func target(_ index: Int, points: Bool) -> Result<Target, Problem> {
            if let id = elementID(value(index)) { return .success(.element(id: id)) }
            if points, let point = Self.point(value(index)) { return .success(.point(at: point)) }
            return .failure(
                invalid("\(name) needs an element ID, an element or [x, y] as argument \(index + 1), so nothing ran."))
        }

        func point(_ index: Int) -> Result<ScreenshotPoint, Problem> {
            guard let point = Self.point(value(index)) else {
                return .failure(
                    invalid(
                        "\(name) needs [x, y], pixels in the latest screenshot, as argument \(index + 1), so nothing ran."
                    ))
            }
            return .success(point)
        }

        /// An options object, or nothing. A name it does not know is an error, so a misspelt option
        /// never silently does the default.
        func options(_ index: Int, _ known: [String]) -> Result<[String: JSONValue], Problem> {
            switch value(index) {
            case nil: return .success([:])
            case .object(let fields):
                if let unknown = fields.keys.sorted().first(where: { !known.contains($0) }) {
                    return .failure(
                        invalid(
                            "\(name) has no option “\(unknown)”, so nothing ran. Its options are "
                                + known.filter { $0 != "disableDiffing" }.joined(separator: ", ") + "."))
                }
                return .success(fields)
            default:
                return .failure(invalid("\(name) takes an options object as argument \(index + 1), so nothing ran."))
            }
        }

        /// `{emit: false}` returns without printing.
        func emit(_ index: Int) -> Result<Bool, Problem> {
            guard case .object(let fields) = value(index), let emit = fields["emit"], emit != .null else {
                return .success(true)
            }
            guard let flag = emit.boolValue else { return .failure(invalid("emit is true or false, so nothing ran.")) }
            return .success(flag)
        }

        private var name: String {
            ["app", "apps", "end", "pdf"].contains(method) ? "computer.\(method)" : "app.\(method)"
        }

        private func elementID(_ value: JSONValue?) -> ElementID? {
            // AX output is text. A regex capture of a printed ID should work without
            // an extra conversion. Reject ambiguous keyboard arguments
            // rather than guessing which argument is the text to send.
            let raw = value?["id"] ?? value
            switch raw {
            case .number(let number): return Self.id(number)
            case .string(let digits) where method != "typeText" && method != "pressKey":
                guard digits.utf8.count <= 12, let id = Int(digits), id >= 0, String(id) == digits else { return nil }
                return ElementID(id)
            default: return nil
            }
        }

        private static func id(_ number: Double) -> ElementID? {
            guard number >= 0, number == number.rounded(), number < 1e12 else { return nil }
            return ElementID(Int(number))
        }

        private static func point(_ value: JSONValue?) -> ScreenshotPoint? {
            guard case .array(let items) = value, items.count == 2, let x = items[0].numberValue,
                let y = items[1].numberValue, x >= 0, y >= 0, x.isFinite, y.isFinite
            else { return nil }
            return ScreenshotPoint(x: x, y: y)
        }
    }
}
