// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

extension ScriptArguments {
    /// Parses `browser.*` calls coming from `Prelude.swift`'s `computer.browsers`, `computer.tabs`,
    /// `computer.tab`, and `Tab` handle methods into typed `BrowserAction` operations.
    static func browserOperation(_ method: String, _ arguments: [JSONValue]) -> Result<ScriptOperation, Problem> {
        let name = String(method.dropFirst("browser.".count))
        switch name {
        case "browsers":
            return .success(.browser(action: .listBrowsers, emit: false))
        case "tabs":
            let profile = arguments.first?.stringValue
            return .success(.browser(action: .listTabs(profile: profile), emit: false))
        case "openTab":
            guard let url = arguments.first?.stringValue, !url.isEmpty else {
                return .failure(browserInvalid("computer.tab(url) needs a URL string or numeric tab ID."))
            }
            let opts = dict(arguments.dropFirst().first)
            let profile = opts?["profile"]?.stringValue
            let foreground = opts?["foreground"]?.boolValue ?? false
            let emit = opts?["emit"]?.boolValue ?? true
            return .success(.browser(action: .openTab(url: url, profile: profile, foreground: foreground), emit: emit))
        case "selectTab":
            guard let raw = arguments.first?.numberValue else {
                return .failure(browserInvalid("computer.tab(tabId) needs a numeric tab ID."))
            }
            let opts = dict(arguments.dropFirst().first)
            let profile = opts?["profile"]?.stringValue
            let emit = opts?["emit"]?.boolValue ?? true
            return .success(.browser(action: .selectTab(tabID: Int(raw), profile: profile), emit: emit))
        default:
            return parseTabMethod(name, arguments)
        }
    }

    private static func parseTabMethod(_ name: String, _ arguments: [JSONValue]) -> Result<ScriptOperation, Problem> {
        let tabID = arguments.first?.numberValue.map(Int.init)
        let args = Array(arguments.dropFirst())
        switch name {
        case "state":
            let opts = dict(args.first)
            let full = opts?["full"]?.boolValue ?? false
            let shot = opts?["screenshot"]?.boolValue ?? false
            let emit = opts?["emit"]?.boolValue ?? true
            return .success(.browser(action: .state(tabID: tabID, full: full, screenshot: shot), emit: emit))
        case "find":
            guard let words = args.first?.stringValue, !words.isEmpty else {
                return .failure(browserInvalid("tab.find(words) needs search text."))
            }
            return .success(.browser(action: .find(tabID: tabID, words: words), emit: false))
        case "screenshot":
            let file = args.first?.stringValue
            let opts = dict(args.first)
            let emit = opts?["emit"]?.boolValue ?? true
            return .success(.browser(action: .screenshot(tabID: tabID, file: file), emit: emit))
        case "click":
            guard let target = parseBrowserTarget(args.first) else {
                return .failure(browserInvalid("tab.click(target) needs an element ID, element object, or [x, y]."))
            }
            let opts = dict(args.dropFirst().first)
            let button =
                (opts?["mouseButton"]?.stringValue ?? opts?["button"]?.stringValue)
                .flatMap(Click.Button.init) ?? .left
            let count = opts?["clickCount"]?.numberValue.map(Int.init) ?? 1
            var modifiers: [KeyModifier] = []
            if let keySpec = opts?["key"]?.stringValue {
                for part in keySpec.split(separator: "+").map(String.init) {
                    if let mod = KeyNames.modifier(part) { modifiers.append(mod) }
                }
            }
            return .success(
                .browser(
                    action: .click(
                        tabID: tabID, target: target, options: Click(button: button, count: count, modifiers: modifiers)
                    ),
                    emit: true))
        case "set":
            guard case .element(let id) = parseBrowserTarget(args.first),
                let text = args.dropFirst().first?.stringValue
            else {
                return .failure(browserInvalid("tab.set(id, text) needs an element ID and text."))
            }
            return .success(.browser(action: .set(tabID: tabID, id: id, text: text), emit: true))
        case "type":
            guard let text = args.first?.stringValue else {
                return .failure(browserInvalid("tab.type(text) needs a string."))
            }
            return .success(.browser(action: .type(tabID: tabID, text: text), emit: true))
        case "paste":
            guard let text = args.first?.stringValue else {
                return .failure(browserInvalid("tab.paste(text) needs a string."))
            }
            return .success(.browser(action: .paste(tabID: tabID, text: text), emit: true))
        case "key":
            guard let spec = args.first?.stringValue else {
                return .failure(browserInvalid("tab.key(keys) needs a key string such as \"Return\" or \"super+s\"."))
            }
            return KeyNames.parse(spec).map { .browser(action: .key(tabID: tabID, chords: $0), emit: true) }
                .mapError { browserInvalid($0.detail) }
        case "scroll":
            guard let target = parseBrowserTarget(args.first),
                let dirRaw = args.dropFirst().first?.stringValue,
                let direction = ScrollDirection(rawValue: dirRaw.lowercased())
            else {
                return .failure(browserInvalid("tab.scroll(target, direction, pages) needs a target and direction."))
            }
            let pages = args.dropFirst(2).first?.numberValue.map(Int.init) ?? 1
            return .success(
                .browser(action: .scroll(tabID: tabID, target: target, direction: direction, pages: pages), emit: true))
        case "drag":
            guard let from = parseBrowserPoint(args.first), let to = parseBrowserPoint(args.dropFirst().first) else {
                return .failure(browserInvalid("tab.drag([x1, y1], [x2, y2]) needs two coordinate pairs."))
            }
            return .success(.browser(action: .drag(tabID: tabID, from: from, to: to), emit: true))
        case "upload":
            guard let target = parseBrowserTarget(args.first) else {
                return .failure(browserInvalid("tab.upload(target, files) needs a target element or [x, y]."))
            }
            let filesArg = args.dropFirst().first
            let files: [String]
            if let one = filesArg?.stringValue {
                files = [one]
            } else if case .array(let list) = filesArg {
                files = list.compactMap(\.stringValue)
            } else {
                return .failure(browserInvalid("tab.upload(target, files) needs a file path or array of paths."))
            }
            return .success(.browser(action: .upload(tabID: tabID, target: target, files: files), emit: true))
        case "goto":
            guard let url = args.first?.stringValue, !url.isEmpty else {
                return .failure(browserInvalid("tab.goto(url) needs a URL."))
            }
            return .success(.browser(action: .goto(tabID: tabID, url: url), emit: true))
        case "back":
            return .success(.browser(action: .back(tabID: tabID), emit: true))
        case "forward":
            return .success(.browser(action: .forward(tabID: tabID), emit: true))
        case "reload":
            return .success(.browser(action: .reload(tabID: tabID), emit: true))
        case "eval":
            guard let expr = args.first?.stringValue else {
                return .failure(browserInvalid("tab.eval(expression) needs a JavaScript string."))
            }
            return .success(.browser(action: .eval(tabID: tabID, expression: expr), emit: false))
        case "selection":
            return .success(.browser(action: .readSelection(tabID: tabID), emit: false))
        case "webmcp":
            if let tool = args.first?.stringValue, !tool.isEmpty {
                let inputJSON: String
                if let arg = args.dropFirst().first {
                    do {
                        let encoded = try WireCoding.encodeLine(arg)
                        inputJSON = String(decoding: encoded, as: UTF8.self).trimmingCharacters(in: .newlines)
                    } catch {
                        inputJSON = "{}"
                    }
                } else {
                    inputJSON = "{}"
                }
                return .success(
                    .browser(action: .webmcpCall(tabID: tabID, tool: tool, inputJSON: inputJSON), emit: false))
            }
            return .success(.browser(action: .webmcpList(tabID: tabID), emit: false))
        case "focus":
            return .success(.browser(action: .focus(tabID: tabID), emit: false))
        case "close":
            return .success(.browser(action: .close(tabID: tabID), emit: false))
        case "detach":
            return .success(.browser(action: .detach(tabID: tabID), emit: false))
        default:
            return .failure(browserInvalid("tab.\(name) is not a function of a tab."))
        }
    }

    private static func parseBrowserTarget(_ value: JSONValue?) -> Target? {
        guard let value else { return nil }
        if let n = value.numberValue { return .element(id: ElementID(Int(n))) }
        if let s = value.stringValue, let n = Int(s.trimmingCharacters(in: .whitespaces)) {
            return .element(id: ElementID(n))
        }
        if let obj = dict(value), let n = obj["id"]?.numberValue { return .element(id: ElementID(Int(n))) }
        if let pt = parseBrowserPoint(value) { return .point(at: pt) }
        return nil
    }

    private static func dict(_ value: JSONValue?) -> [String: JSONValue]? {
        guard case .object(let d) = value else { return nil }
        return d
    }

    private static func parseBrowserPoint(_ value: JSONValue?) -> ScreenshotPoint? {
        guard case .array(let arr) = value, arr.count == 2,
            let x = arr[0].numberValue, let y = arr[1].numberValue
        else { return nil }
        return ScreenshotPoint(x: x, y: y)
    }

    private static func browserInvalid(_ detail: String) -> Problem {
        Problem(.invalidCommand, detail: detail)
    }
}
