// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Wire

/// Turns one line an agent typed into a command. The same rules serve `computer click 12` and a
/// batch line, so an agent learns one grammar: words are separated by spaces, and a text argument
/// is everything after the command (and its ID) and one space, exactly, with `\n`, `\t` and `\\`
/// for a line break, a tab and a backslash. Quotes are ordinary text.
enum CommandParser {
    static func parse(_ line: String) -> Result<BatchLine, Problem> {
        let (verb, rest) = split(line)
        let parsed: Result<Command, Problem> =
            switch verb {
            case "app": required(rest, "app", example: "computer app TextEdit").map { .app(name: $0) }
            case "apps": noArguments(rest, "apps").map { .apps }
            case "open": open(rest)
            case "window": required(rest, "window", example: "computer window Untitled").map { .window(title: $0) }
            case "state": state(rest)
            case "find": required(rest, "find", example: "computer find Save").map { .find(words: $0) }
            case "screenshot": screenshot(rest)
            case "click": click(rest)
            case "set": idAndText(rest, "set", example: "computer set 4 Hello").map { .set(id: $0, text: unescape($1)) }
            case "type": text(rest, "type", example: "computer type Hello").map { .type(text: unescape($0)) }
            case "paste":
                text(rest, "paste", example: "computer paste Dear Sam,\\n\\nThanks.").map {
                    .paste(text: unescape($0))
                }
            case "key": key(rest)
            case "scroll": scroll(rest)
            case "drag": drag(rest)
            case "select": select(rest)
            case "action":
                idAndText(rest, "action", example: "computer action 7 Raise").map { .action(id: $0, name: $1) }
            case "menu": menu(rest)
            case "wait": wait(rest)
            case "ask": ask(rest)
            case "end", "doctor", "setup":
                .failure(
                    invalid("`\(verb)` can't be a line in a batch, so nothing ran. Run `computer \(verb)` on its own."))
            case "js":
                .failure(invalid("`js` can't be a line in a batch, so nothing ran. Run `computer js` on its own."))
            default: .failure(unknownCommand(verb))
            }
        return parsed.map { BatchLine(text: line, command: $0) }
    }

    /// Lines of a batch: blank lines and lines starting with `#` are skipped.
    static func parseBatch(_ text: String) -> Result<[BatchLine], Problem> {
        var lines: [BatchLine] = []
        for (index, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            switch parse(trimmed) {
            case .success(let parsed): lines.append(parsed)
            case .failure(let problem):
                return .failure(
                    Problem(
                        .invalidCommand, detail: "Line \(index + 1): \(problem.detail)",
                        context: ["line": .number(Double(index + 1))]))
            }
        }
        guard !lines.isEmpty else {
            return .failure(invalid("The batch has no commands, so nothing ran. Send one command per line."))
        }
        if lines.count > 1, let alone = lines.first(where: { $0.command.waitsForPerson }) {
            let verb = split(alone.text).0
            return .failure(
                invalid("`\(verb)` can't be a line in a batch, so nothing ran. Run `computer \(verb)` on its own."))
        }
        return .success(lines)
    }

    /// `\n` is a line break, `\t` a tab and `\\` a backslash; any other backslash stays as it is.
    static func unescape(_ text: String) -> String {
        var result = ""
        var iterator = text.makeIterator()
        while let character = iterator.next() {
            guard character == "\\" else {
                result.append(character)
                continue
            }
            switch iterator.next() {
            case "n": result.append("\n")
            case "t": result.append("\t")
            case "\\": result.append("\\")
            case let other?: result.append("\\" + String(other))
            case nil: result.append("\\")
            }
        }
        return result
    }

    private static func state(_ rest: String) -> Result<Command, Problem> {
        var full = false
        var screenshot = false
        for word in words(rest) {
            switch word {
            case "--full": full = true
            case "--screenshot": screenshot = true
            default: return .failure(invalid("`state` takes --full and --screenshot, not “\(word)”, so nothing ran."))
            }
        }
        return .success(.state(full: full, screenshot: screenshot))
    }

    private static func screenshot(_ rest: String) -> Result<Command, Problem> {
        let words = words(rest)
        if words.isEmpty { return .success(.screenshot(file: nil)) }
        guard words.count == 2, words[0] == "--out" else {
            return .failure(invalid("`screenshot` takes only --out <file>, so nothing ran."))
        }
        return .success(.screenshot(file: words[1]))
    }

    private static func click(_ rest: String) -> Result<Command, Problem> {
        var words = words(rest)
        guard !words.isEmpty else { return .failure(missing("click", example: "computer click 12")) }
        let target: Target
        switch self.target(words.removeFirst()) {
        case .success(let parsed): target = parsed
        case .failure(let problem): return .failure(problem)
        }
        var button = Click.Button.left
        var count = 1
        var modifiers: [KeyModifier] = []
        while !words.isEmpty {
            let option = words.removeFirst()
            switch option {
            case "--right": button = .right
            case "--middle": button = .middle
            case "--double": count = 2
            case "--count":
                guard let value = words.first.flatMap({ Int($0) }), (1...3).contains(value) else {
                    return .failure(invalid("`--count` takes 1, 2 or 3, so nothing ran."))
                }
                words.removeFirst()
                count = value
            case "--with":
                guard let keys = words.first else {
                    return .failure(invalid("`--with` needs modifiers such as super or shift, so nothing ran."))
                }
                words.removeFirst()
                for name in keys.split(separator: "+").map(String.init) {
                    guard let modifier = KeyNames.modifier(name) else {
                        return .failure(
                            invalid("“\(name)” is not a modifier, so nothing ran. Use super, ctrl, alt or shift."))
                    }
                    modifiers.append(modifier)
                }
            default:
                return .failure(
                    invalid(
                        "`click` takes --right, --middle, --double, --count <n> and --with <keys>, not “\(option)”, so "
                            + "nothing ran."))
            }
        }
        if case .element = target, count > 2 {
            return .failure(
                invalid(
                    "A triple click works only on x,y, so nothing ran. Take a screenshot and click the element's "
                        + "position."))
        }
        return .success(.click(target: target, options: Click(button: button, count: count, modifiers: modifiers)))
    }

    private static func key(_ rest: String) -> Result<Command, Problem> {
        KeyNames.parse(rest).map { .key(chords: $0) }.mapError { invalid($0.detail) }
    }

    private static func scroll(_ rest: String) -> Result<Command, Problem> {
        let words = words(rest)
        guard words.count == 2 || words.count == 3 else {
            return .failure(missing("scroll", example: "computer scroll 7 down 2"))
        }
        guard let direction = ScrollDirection(rawValue: words[1].lowercased()) else {
            return .failure(invalid("Scroll up, down, left or right, not “\(words[1])”, so nothing ran."))
        }
        var pages = 1
        if words.count == 3 {
            guard let value = Int(words[2]), (1...Self.maximumPages).contains(value) else {
                return .failure(invalid("Pages must be a whole number from 1 to \(maximumPages), so nothing ran."))
            }
            pages = value
        }
        return target(words[0]).map { .scroll(target: $0, direction: direction, pages: pages) }
    }

    private static func drag(_ rest: String) -> Result<Command, Problem> {
        let words = words(rest)
        guard words.count == 2, let from = point(words[0]), let to = point(words[1]) else {
            return .failure(invalid("`drag` takes two points, so nothing ran. Example: computer drag 100,200 400,200"))
        }
        return .success(.drag(from: from, to: to))
    }

    /// `select <id> <text> [--before|--after] [--prefix <text>] [--suffix <text>]`. The options come
    /// last, so the text may contain spaces.
    private static func select(_ rest: String) -> Result<Command, Problem> {
        var text: String
        let id: ElementID
        switch idAndText(rest, "select", example: "computer select 2 Buy milk --after") {
        case .success(let parsed): (id, text) = parsed
        case .failure(let problem): return .failure(problem)
        }
        var placement = Selection.Placement.text
        var prefix: String?
        var suffix: String?
        while true {
            if let option = [" --before", " --after"].first(where: text.hasSuffix) {
                placement = option == " --before" ? .before : .after
                text = String(text.dropLast(option.count))
            } else if let range = text.range(of: " --prefix ", options: .backwards) {
                prefix = unescape(String(text[range.upperBound...]))
                text = String(text[..<range.lowerBound])
            } else if let range = text.range(of: " --suffix ", options: .backwards) {
                suffix = unescape(String(text[range.upperBound...]))
                text = String(text[..<range.lowerBound])
            } else {
                break
            }
        }
        return .success(
            .select(
                id: id, text: unescape(text), selection: Selection(placement: placement, prefix: prefix, suffix: suffix)
            ))
    }

    /// `menu File > Save As…`: the items from the menu bar down, separated by `>`.
    private static func menu(_ rest: String) -> Result<Command, Problem> {
        let path = rest.split(separator: ">", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard !rest.isEmpty, !path.contains(where: \.isEmpty) else {
            return .failure(missing("menu", example: "computer menu File > New"))
        }
        return .success(.menu(path: path))
    }

    /// `wait [ask] [--for 30m]`: the ask is optional (the session has one at a time); the duration is
    /// a whole number of seconds, or of minutes or hours with `m` or `h`.
    private static func wait(_ rest: String) -> Result<Command, Problem> {
        var words = words(rest)
        var ask: String?
        var seconds: Int?
        while !words.isEmpty {
            let word = words.removeFirst()
            if word == "--for" {
                guard let value = words.first.flatMap(duration), (1...maximumWait).contains(value) else {
                    return .failure(
                        invalid("`--for` takes a duration up to 2h, such as 90s or 30m, so nothing ran."))
                }
                words.removeFirst()
                seconds = value
            } else if ask == nil, !word.hasPrefix("-") {
                ask = word
            } else {
                return .failure(invalid("`wait` takes an ask and --for <duration>, not “\(word)”, so nothing ran."))
            }
        }
        return .success(.wait(ask: ask, seconds: seconds))
    }

    /// `ask <reason> [--until-gone <id>] <words for the person>`.
    private static func ask(_ rest: String) -> Result<Command, Problem> {
        let example = "computer ask sign-in --until-gone 91 Google wants your password before it opens the budget."
        let reasons = AskReason.agentReasons.map(\.rawValue)
        var (reasonWord, text) = split(rest)
        guard let reason = AskReason(rawValue: reasonWord), AskReason.agentReasons.contains(reason) else {
            return .failure(
                invalid(
                    "`ask` starts with a reason (\(reasons.joined(separator: ", "))), not “\(reasonWord)”, so "
                        + "nothing ran. Example: \(example)"))
        }
        var untilGone: ElementID?
        if text.hasPrefix("--until-gone ") {
            let (_, after) = split(text)
            let (idWord, words) = split(after)
            guard let id = elementID(idWord) else {
                return .failure(invalid("`--until-gone` takes an element ID, not “\(idWord)”, so nothing ran."))
            }
            untilGone = id
            text = words
        }
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .failure(missing("ask", example: example))
        }
        return .success(.ask(reason: reason, untilGone: untilGone, words: unescape(text)))
    }

    /// Seconds in `90`, `90s`, `30m` or `2h`.
    private static func duration(_ word: String) -> Int? {
        let unit = word.last.flatMap { ["s": 1, "m": 60, "h": 3_600][String($0)] }
        let number = unit == nil ? word : String(word.dropLast())
        guard !number.isEmpty, number.allSatisfy(\.isASCII), let value = Int(number), value > 0 else { return nil }
        return value * (unit ?? 1)
    }

    /// `wait --for` waits at most two hours: an ask lives an hour, and a longer wait is a stuck shell.
    private static let maximumWait = 7_200

    /// A batch line asks for at most this many pages in one scroll.
    private static let maximumPages = 50

    /// The command word, and everything after the first space.
    private static func split(_ line: String) -> (String, String) {
        guard let space = line.firstIndex(of: " ") else { return (line, "") }
        return (String(line[..<space]), String(line[line.index(after: space)...]))
    }

    private static func words(_ text: String) -> [String] {
        text.split(separator: " ").map(String.init)
    }

    private static func target(_ word: String) -> Result<Target, Problem> {
        if let id = elementID(word) { return .success(.element(id: id)) }
        if let point = point(word) { return .success(.point(at: point)) }
        return .failure(
            invalid(
                "“\(word)” is not an element ID or x,y, so nothing ran. Use the number that starts an element's line."))
    }

    private static func elementID(_ word: String) -> ElementID? {
        guard !word.isEmpty, word.allSatisfy(\.isASCII), let value = Int(word), value >= 0 else { return nil }
        return ElementID(value)
    }

    private static func point(_ word: String) -> ScreenshotPoint? {
        let parts = word.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2, let x = Double(parts[0]), let y = Double(parts[1]), x >= 0, y >= 0,
            x.isFinite, y.isFinite
        else { return nil }
        return ScreenshotPoint(x: x, y: y)
    }

    private static func idAndText(
        _ rest: String, _ verb: String, example: String
    ) -> Result<(ElementID, String), Problem> {
        let (first, text) = split(rest)
        guard let id = elementID(first), !text.isEmpty else { return .failure(missing(verb, example: example)) }
        return .success((id, text))
    }

    private static func required(_ rest: String, _ verb: String, example: String) -> Result<String, Problem> {
        let trimmed = rest.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? .failure(missing(verb, example: example)) : .success(trimmed)
    }

    /// Text is kept exactly, spaces included.
    private static func text(_ rest: String, _ verb: String, example: String) -> Result<String, Problem> {
        rest.isEmpty ? .failure(missing(verb, example: example)) : .success(rest)
    }

    /// `open <url>`: a web address only. An app name is what `app` takes, which agents reach for
    /// with this verb.
    private static func open(_ rest: String) -> Result<Command, Problem> {
        let address = rest.trimmingCharacters(in: .whitespaces)
        guard !address.isEmpty else { return .failure(missing("open", example: "computer open https://example.com")) }
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
            ["http", "https"].contains(scheme),
            url.host != nil
        else {
            return .failure(
                invalid(
                    "`open` takes a web address starting with https:// or http://, so nothing ran. To open an app, "
                        + "run `computer app \(address)`."))
        }
        return .success(.open(url: address))
    }

    private static func noArguments(_ rest: String, _ verb: String) -> Result<Void, Problem> {
        rest.trimmingCharacters(in: .whitespaces).isEmpty
            ? .success(()) : .failure(invalid("`\(verb)` takes no arguments, so nothing ran."))
    }

    private static func missing(_ verb: String, example: String) -> Problem {
        invalid("`\(verb)` is missing its arguments, so nothing ran. Example: \(example)")
    }

    private static func unknownCommand(_ verb: String) -> Problem {
        let known = [
            "app", "apps", "window", "open", "state", "find", "screenshot", "click", "set", "type", "paste", "key",
            "scroll", "drag", "select", "action", "menu", "wait", "ask", "end", "doctor",
        ]
        let suggestion = suggestions[verb.lowercased()] ?? known.first { $0 == verb.lowercased() }
        var detail = "Unknown command “\(verb)”, so nothing ran."
        if let suggestion { detail += " Did you mean `\(suggestion)`?" }
        return invalid(detail + " Run `computer --help` to see all commands.")
    }

    /// Words agents reach for, from other tools, and the command that does it here.
    private static let suggestions: [String: String] = [
        "tap": "click", "press": "key", "presskey": "key", "hotkey": "key", "typetext": "type", "setvalue": "set",
        "getapp": "app", "launch": "app", "openurl": "open", "navigate": "open", "listapps": "apps",
        "getaxstate": "state", "look": "state",
        "read": "state", "getscreenshot": "screenshot", "selecttext": "select", "performsecondaryaction": "action",
        "search": "find", "write": "type", "doubleclick": "click", "rightclick": "click",
    ]

    static func invalid(_ detail: String) -> Problem {
        Problem(.invalidCommand, detail: detail)
    }
}
