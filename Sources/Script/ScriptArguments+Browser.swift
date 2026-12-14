// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

extension ScriptArguments {
    /// Parses `browser.*` calls coming from `Prelude.swift`'s `computer.browsers`, `computer.tabs`,
    /// `computer.tab`, and `Tab` handle methods into typed `BrowserAction` operations.
    static func browserOperation(_ method: String, _ arguments: [JSONValue]) -> Result<ScriptOperation, Problem> {
        let name = String(method.dropFirst("browser.".count))
        let options: JSONValue? =
            switch name {
            case "openTab", "selectTab", "parallel": arguments.dropFirst().first
            case "tx": arguments.dropFirst(2).first
            case "run": arguments.first
            default: nil
            }
        if let raw = dict(options)?["profile"], raw.stringValue == nil {
            return .failure(browserInvalid("Use a browser profile ID or name. No steps ran."))
        }
        switch name {
        case "browsers":
            return .success(.browser(action: .listBrowsers, emit: false))
        case "resolveBrowser":
            guard let filter = arguments.first, filter != .null else {
                return .success(.browser(action: .resolveBrowser(profile: nil), emit: false))
            }
            guard let name = filter.stringValue else {
                return .failure(browserInvalid("Choose a browser profile by its exact ID or name."))
            }
            return .success(.browser(action: .resolveBrowser(profile: name), emit: false))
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
            let action = BrowserAction.openTab(
                url: url, profile: profile, foreground: foreground, preferDownloads: opts?["preferDownloads"]?.boolValue
            )
            return .success(.browser(action: action, emit: emit))
        case "selectTab":
            guard let raw = arguments.first.flatMap(BrowserAction.tabID) else {
                return .failure(browserInvalid("computer.tab(tabId) needs a numeric tab ID."))
            }
            let opts = dict(arguments.dropFirst().first)
            let profile = opts?["profile"]?.stringValue
            let emit = opts?["emit"]?.boolValue ?? true
            let key = arguments.dropFirst(2).first
            if let key, key != .null && key.stringValue == nil {
                return .failure(browserInvalid("Use a tab from computer.tabs()."))
            }
            return .success(
                .browser(action: .selectTab(tabID: raw, profile: profile), emit: emit, profileKey: key?.stringValue))
        case "run":
            guard let spec = dict(arguments.first) else {
                return .failure(browserInvalid("computer.run(spec) needs { url?, steps, close?, profile? }."))
            }
            let stepsVal = spec["steps"] ?? .array([])
            guard case .array = stepsVal else {
                return .failure(browserInvalid("computer.run needs a steps array."))
            }
            let stepsJSON = encodeSteps(stepsVal)
            let tabID = spec["tabId"].flatMap(BrowserAction.tabID)
            if spec["tabId"] != nil && tabID == nil {
                return .failure(browserInvalid("Use a valid tab ID. No steps ran."))
            }
            let profile = spec["profile"]?.stringValue
            let url = spec["url"]?.stringValue
            let foreground = spec["foreground"]?.boolValue ?? false
            let closeAfter = spec["close"]?.boolValue ?? spec["closeAfter"]?.boolValue ?? false
            let emit = spec["emit"]?.boolValue ?? true
            return .success(
                .browser(
                    action: .transaction(
                        tabID: tabID, profile: profile, url: url, foreground: foreground, closeAfter: closeAfter,
                        stepsJSON: stepsJSON),
                    emit: emit))
        case "parallel":
            guard let tasksVal = arguments.first, case .array = tasksVal else {
                return .failure(browserInvalid("computer.parallel(tasks) needs an array of tab tasks."))
            }
            let opts = dict(arguments.dropFirst().first)
            let profile = opts?["profile"]?.stringValue
            let emit = opts?["emit"]?.boolValue ?? true
            return .success(
                .browser(
                    action: .parallel(profile: profile, tasksJSON: encodeCompactJSON(tasksVal)),
                    emit: emit))
        case "skill":
            guard let op = arguments.first?.stringValue, !op.isEmpty else {
                return .failure(browserInvalid("computer.skill needs an operation (list, save, run, delete)."))
            }
            let skillName = arguments.dropFirst().first?.stringValue
            let payload = arguments.dropFirst(2).first.map(encodeCompactJSON)
            return .success(
                .browser(
                    action: .skill(op: op, name: skillName, payloadJSON: payload),
                    emit: op == "run"))
        case "jev":
            guard let op = arguments.first?.stringValue, !op.isEmpty else {
                return .failure(browserInvalid("computer.jev needs an operation."))
            }
            let payload = arguments.dropFirst().first.map(encodeCompactJSON) ?? "{}"
            return .success(.browser(action: .jev(op: op, payloadJSON: payload), emit: false))
        default:
            guard case .object(let handle) = arguments.first, let key = handle["profileId"]?.stringValue,
                let tab = handle["tabId"].flatMap(BrowserAction.tabID)
            else { return .failure(browserInvalid("Use a tab returned by computer.tab().")) }
            return parseTabMethod(name, tabID: tab, args: Array(arguments.dropFirst())).map { operation in
                guard case .browser(let action, let emit, _) = operation else { return operation }
                return .browser(action: action, emit: emit, profileKey: key)
            }
        }
    }

    private static func parseTabMethod(
        _ name: String, tabID: Int, args: [JSONValue]
    ) -> Result<ScriptOperation, Problem> {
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
        case "elements":
            return .success(.browser(action: .find(tabID: tabID, words: ""), emit: false))
        case "screenshot":
            let file = args.first?.stringValue
            let opts = dict(args.first)
            let emit = opts?["emit"]?.boolValue ?? true
            var region: [Int]?
            if let value = opts?["region"] {
                guard case .array(let parts) = value, parts.count == 4,
                    parts.allSatisfy({ part in
                        guard let n = part.numberValue else { return false }
                        return (0...65535).contains(n) && n.rounded() == n
                    })
                else { return .failure(browserInvalid("Use region: [x, y, width, height] in viewport pixels.")) }
                region = parts.compactMap { $0.numberValue.map(Int.init) }
            }
            return .success(.browser(action: .screenshot(tabID: tabID, file: file, region: region), emit: emit))
        case "click":
            if let target = parseBrowserTarget(args.first) {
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
                            tabID: tabID, target: target,
                            options: Click(button: button, count: count, modifiers: modifiers)),
                        emit: true))
            }
            guard let semantic = args.first, isSemanticLocator(semantic) else {
                return .failure(
                    browserInvalid("tab.click(target) needs an element ID, semantic label, locator object, or [x, y]."))
            }
            let opts = dict(args.dropFirst().first)
            var step: [String: JSONValue] = ["op": .string("click"), "target": semantic]
            if let button = opts?["mouseButton"]?.stringValue ?? opts?["button"]?.stringValue {
                step["button"] = .string(button)
            }
            if let count = opts?["clickCount"]?.numberValue { step["count"] = .number(count) }
            return .success(
                .browser(
                    action: .transaction(
                        tabID: tabID, profile: nil, url: nil, foreground: false, closeAfter: false,
                        stepsJSON: encodeCompactJSON(.array([.object(step)]))),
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
            let filesArg = args.dropFirst().first
            let files: [String]
            if let one = filesArg?.stringValue {
                files = [one]
            } else if case .array(let list) = filesArg {
                files = list.compactMap(\.stringValue)
                guard !files.isEmpty, files.count == list.count else {
                    return .failure(browserInvalid("tab.upload needs a nonempty list of file paths."))
                }
            } else {
                return .failure(browserInvalid("tab.upload(target, files) needs a file path or array of paths."))
            }
            if let target = parseBrowserTarget(args.first) {
                return .success(.browser(action: .upload(tabID: tabID, target: target, files: files), emit: true))
            }
            let semantic = args.first ?? .string("file")
            let step: JSONValue = .object([
                "op": .string("upload"),
                "target": semantic,
                "files": .array(files.map(JSONValue.string)),
            ])
            return .success(
                .browser(
                    action: .transaction(
                        tabID: tabID, profile: nil, url: nil, foreground: false, closeAfter: false,
                        stepsJSON: encodeCompactJSON(.array([step]))),
                    emit: true))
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
        case "tx":
            guard let stepsVal = args.first, case .array = stepsVal else {
                return .failure(browserInvalid("tab.run(steps) needs an array of steps."))
            }
            let opts = dict(args.dropFirst().first)
            let closeAfter = opts?["close"]?.boolValue ?? opts?["closeAfter"]?.boolValue ?? false
            let emit = opts?["emit"]?.boolValue ?? true
            return .success(
                .browser(
                    action: .transaction(
                        tabID: tabID, profile: opts?["profile"]?.stringValue, url: nil, foreground: false,
                        closeAfter: closeAfter,
                        stepsJSON: encodeSteps(stepsVal)),
                    emit: emit))
        case "fill":
            guard let target = args.first, let value = args.dropFirst().first?.stringValue else {
                return .failure(browserInvalid("tab.fill(target, value) needs a target and text value."))
            }
            let opts = dict(args.dropFirst(2).first)
            let enter = opts?["enter"]?.boolValue == true
            if !enter, case .element(let id) = parseBrowserTarget(target) {
                return .success(.browser(action: .set(tabID: tabID, id: id, text: value), emit: true))
            }
            var step: [String: JSONValue] = [
                "op": .string("fill"), "target": normalizeStepTarget(target), "value": .string(value),
            ]
            if case .element(let id) = parseBrowserTarget(target) { step["elementId"] = .number(Double(id.rawValue)) }
            if enter { step["enter"] = .bool(true) }
            return .success(
                .browser(
                    action: .transaction(
                        tabID: tabID, profile: nil, url: nil, foreground: false, closeAfter: false,
                        stepsJSON: encodeCompactJSON(.array([.object(step)]))),
                    emit: true))
        case "check", "uncheck":
            guard let target = args.first else {
                return .failure(browserInvalid("tab.\(name)(target) needs a label or locator."))
            }
            var step: [String: JSONValue] = ["op": .string(name), "target": normalizeStepTarget(target)]
            if case .element(let id) = parseBrowserTarget(target) { step["elementId"] = .number(Double(id.rawValue)) }
            return .success(
                .browser(
                    action: .transaction(
                        tabID: tabID, profile: nil, url: nil, foreground: false, closeAfter: false,
                        stepsJSON: encodeCompactJSON(.array([.object(step)]))),
                    emit: true))
        case "waitFor":
            var step: [String: JSONValue] = ["op": .string("waitFor")]
            if let text = args.first?.stringValue {
                step["text"] = .string(text)
            } else if let obj = dict(args.first) {
                for (k, v) in obj { step[k] = v }
            } else {
                return .failure(
                    browserInvalid("tab.waitFor(textOrOptions) needs text or { text, selector, timeoutMs }."))
            }
            if let ms = args.dropFirst().first?.numberValue { step["timeoutMs"] = .number(ms) }
            return .success(
                .browser(
                    action: .transaction(
                        tabID: tabID, profile: nil, url: nil, foreground: false, closeAfter: false,
                        stepsJSON: encodeCompactJSON(.array([.object(step)]))),
                    emit: true))
        case "read":
            if let raw = args.first?.stringValue, !raw.isEmpty {
                let standard = ["affordances", "headings", "list", "links", "text", "title"]
                if standard.contains(raw.lowercased()) {
                    return .success(
                        .browser(action: .read(tabID: tabID, what: raw.lowercased(), selector: nil), emit: false))
                }
                return .success(.browser(action: .read(tabID: tabID, what: "selector", selector: raw), emit: false))
            }
            if let obj = dict(args.first) {
                let what = obj["what"]?.stringValue ?? "affordances"
                let selector = obj["selector"]?.stringValue ?? obj["css"]?.stringValue
                return .success(.browser(action: .read(tabID: tabID, what: what, selector: selector), emit: false))
            }
            return .success(.browser(action: .read(tabID: tabID, what: "affordances", selector: nil), emit: false))
        case "ocr":
            let query = args.first?.stringValue
            return .success(.browser(action: .ocr(tabID: tabID, query: query), emit: false))
        case "clickText":
            guard let text = args.first?.stringValue, !text.isEmpty else {
                return .failure(browserInvalid("tab.clickText(text) needs visible text to locate."))
            }
            return .success(.browser(action: .clickText(tabID: tabID, text: text), emit: true))
        case "network":
            let action = BrowserAction.network(tabID: tabID, download: args.first?.stringValue)
            return .success(.browser(action: action, emit: false))
        case "fetch":
            guard let url = args.first?.stringValue, !url.isEmpty else {
                return .failure(browserInvalid("tab.fetch(url, options) needs a URL."))
            }
            let opts = dict(args.dropFirst().first)
            let method = opts?["method"]?.stringValue ?? "GET"
            let body: String?
            if let rawBody = opts?["body"] {
                body = rawBody.stringValue ?? encodeCompactJSON(rawBody)
            } else {
                body = nil
            }
            let headersJSON = opts?["headers"].map(encodeCompactJSON)
            return .success(
                .browser(
                    action: .fetch(tabID: tabID, url: url, method: method, body: body, headersJSON: headersJSON),
                    emit: false))
        default:
            return .failure(browserInvalid("tab.\(name) is not a function of a tab."))
        }
    }

    // A target copied from the tree means the same thing in tab.run as in tab.upload.
    // Keep the ID explicit so a stale target cannot fall through to a matching page label.
    private static func encodeSteps(_ value: JSONValue) -> String {
        guard case .array(let steps) = value else { return encodeCompactJSON(value) }
        return encodeCompactJSON(
            .array(
                steps.map { step in
                    guard case .object(var fields) = step, fields["elementId"] == nil,
                        case .element(let id) = parseBrowserTarget(fields["target"])
                    else { return step }
                    fields["elementId"] = .number(Double(id.rawValue))
                    return .object(fields)
                }))
    }

    private static func parseBrowserTarget(_ value: JSONValue?) -> Target? {
        guard let value else { return nil }
        if let raw = value.numberValue, let n = Int(exactly: raw) { return .element(id: ElementID(n)) }
        if let s = value.stringValue, let n = Int(s.trimmingCharacters(in: .whitespaces)) {
            return .element(id: ElementID(n))
        }
        if let obj = dict(value), let raw = obj["id"]?.numberValue, let n = Int(exactly: raw) {
            return .element(id: ElementID(n))
        }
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

    private static func normalizeStepTarget(_ value: JSONValue) -> JSONValue {
        if let obj = dict(value), obj["id"]?.numberValue != nil,
            let title = obj["title"]?.stringValue, !title.isEmpty
        {
            var locator: [String: JSONValue] = ["label": .string(title)]
            if let role = obj["role"]?.stringValue, !role.isEmpty { locator["role"] = .string(role) }
            return .object(locator)
        }
        return value
    }

    private static func isSemanticLocator(_ value: JSONValue) -> Bool {
        if let s = value.stringValue, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        if case .object = value { return true }
        return false
    }

    private static func encodeCompactJSON(_ value: JSONValue) -> String {
        do {
            let data = try WireCoding.encodeLine(value)
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        } catch {
            return "{}"
        }
    }

    private static func browserInvalid(_ detail: String) -> Problem {
        Problem(.invalidCommand, detail: detail)
    }
}
