// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Wire

/// Parses and executes `computer browsers`, `computer tabs`, and `computer tab ...` commands.
struct BrowserCommand {
    let output: Output
    let shell: AgentShell
    let deadline: Deadline
    let session: SessionKey?
    let action: BrowserAction

    func run() async -> Int32 {
        guard let app = AppInstall.enclosingThisExecutable() else { return output.fail(HostClient.notInsideApp) }
        let connection: HostConnection
        switch await HostClient(app: app, deadline: deadline, shell: shell).connect() {
        case .success(let connected): connection = connected
        case .failure(let problem): return output.fail(problem)
        }
        let request = BrowserRequest(
            session: session?.rawValue,
            shell: shell,
            deadline: deadline.earlier(by: Timing.replyGrace),
            action: action)
        switch connection.call(.browser(request), expecting: BrowserReply.self, deadline: deadline) {
        case .failure(let problem):
            return output.fail(problem)
        case .success(let reply):
            if let problem = reply.problem {
                return output.fail(problem)
            }
            if output.json || !reply.output.isEmpty {
                output.result(reply, text: reply.output)
            }
            return 0
        }
    }

    /// Parses `browsers`, `tabs`, or `tab ...` CLI arguments into a typed `BrowserAction`.
    static func parse(verb: String, args: [String]) -> Result<BrowserAction, Problem> {
        switch verb {
        case "browsers":
            guard args.isEmpty else {
                return .failure(CommandParser.invalid("`browsers` takes no arguments, so nothing ran."))
            }
            return .success(.listBrowsers)
        case "tabs":
            return parseListTabs(args)
        case "tab":
            return parseTab(args)
        default:
            return .failure(CommandParser.invalid("Unknown browser command “\(verb)”."))
        }
    }

    private static func parseListTabs(_ args: [String]) -> Result<BrowserAction, Problem> {
        if args.isEmpty { return .success(.listTabs(profile: nil)) }
        guard args.count == 2, args[0] == "--profile" else {
            return .failure(CommandParser.invalid("`tabs` takes only `--profile <name>`, so nothing ran."))
        }
        return .success(.listTabs(profile: args[1]))
    }

    private static func parseTab(_ args: [String]) -> Result<BrowserAction, Problem> {
        var words = args
        guard let first = words.first else {
            return .failure(
                CommandParser.invalid(
                    "`tab` needs a tab ID, `new <url>`, or an action (`state`, `click`, `upload`, `screenshot`)."))
        }

        // `computer tab new <url> [--profile <name>] [--foreground]`
        if first == "new" {
            words.removeFirst()
            return parseOpenTab(words)
        }

        // Optional leading numeric tab ID: `computer tab 42 [subcommand ...]`
        var explicitTabID: Int?
        if let id = Int(first) {
            explicitTabID = id
            words.removeFirst()
            if words.isEmpty {
                return .success(.selectTab(tabID: id, profile: nil))
            }
            if words.count == 2, words[0] == "--profile" {
                return .success(.selectTab(tabID: id, profile: words[1]))
            }
        }

        guard let sub = words.first else {
            return .failure(CommandParser.invalid("`tab` needs an action."))
        }
        let rest = Array(words.dropFirst())
        switch sub {
        case "state":
            var full = false
            var screenshot = false
            for flag in rest {
                switch flag {
                case "--full": full = true
                case "--screenshot": screenshot = true
                default:
                    return .failure(CommandParser.invalid("`tab state` takes --full and --screenshot, not “\(flag)”."))
                }
            }
            return .success(.state(tabID: explicitTabID, full: full, screenshot: screenshot))
        case "find":
            let query = rest.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            guard !query.isEmpty else {
                return .failure(CommandParser.invalid("`tab find` needs words to search for."))
            }
            return .success(.find(tabID: explicitTabID, words: query))
        case "screenshot":
            if rest.isEmpty { return .success(.screenshot(tabID: explicitTabID, file: nil)) }
            guard rest.count == 2, rest[0] == "--out" else {
                return .failure(CommandParser.invalid("`tab screenshot` takes only `--out <file>`."))
            }
            return .success(.screenshot(tabID: explicitTabID, file: rest[1]))
        case "click":
            return parseClick(tabID: explicitTabID, args: rest)
        case "set":
            guard rest.count >= 2, let id = Int(rest[0]) else {
                return .failure(CommandParser.invalid("`tab set` needs `<elementId> <text>`."))
            }
            let text = CommandParser.unescape(rest.dropFirst().joined(separator: " "))
            return .success(.set(tabID: explicitTabID, id: ElementID(id), text: text))
        case "type":
            guard !rest.isEmpty else { return .failure(CommandParser.invalid("`tab type` needs text.")) }
            return .success(.type(tabID: explicitTabID, text: CommandParser.unescape(rest.joined(separator: " "))))
        case "paste":
            guard !rest.isEmpty else { return .failure(CommandParser.invalid("`tab paste` needs text.")) }
            return .success(.paste(tabID: explicitTabID, text: CommandParser.unescape(rest.joined(separator: " "))))
        case "key":
            let spec = rest.joined(separator: " ")
            return KeyNames.parse(spec).map { .key(tabID: explicitTabID, chords: $0) }
                .mapError { CommandParser.invalid($0.detail) }
        case "scroll":
            return parseScroll(tabID: explicitTabID, args: rest)
        case "drag":
            guard rest.count == 2, let from = parsePoint(rest[0]), let to = parsePoint(rest[1]) else {
                return .failure(CommandParser.invalid("`tab drag` needs `<x,y> <x,y>`."))
            }
            return .success(.drag(tabID: explicitTabID, from: from, to: to))
        case "upload":
            guard rest.count >= 2 else {
                return .failure(CommandParser.invalid("`tab upload` needs `<id|x,y> <filePath> [...]`."))
            }
            switch parseTarget(rest[0]) {
            case .failure(let problem): return .failure(problem)
            case .success(let target):
                return .success(.upload(tabID: explicitTabID, target: target, files: Array(rest.dropFirst())))
            }
        case "goto":
            guard rest.count == 1 else { return .failure(CommandParser.invalid("`tab goto` needs `<url>`.")) }
            return .success(.goto(tabID: explicitTabID, url: rest[0]))
        case "back":
            return .success(.back(tabID: explicitTabID))
        case "forward":
            return .success(.forward(tabID: explicitTabID))
        case "reload":
            return .success(.reload(tabID: explicitTabID))
        case "eval":
            guard !rest.isEmpty else { return .failure(CommandParser.invalid("`tab eval` needs a JS expression.")) }
            return .success(.eval(tabID: explicitTabID, expression: rest.joined(separator: " ")))
        case "selection":
            return .success(.readSelection(tabID: explicitTabID))
        case "webmcp":
            if rest.isEmpty { return .success(.webmcpList(tabID: explicitTabID)) }
            let tool = rest[0]
            let json = rest.count > 1 ? rest.dropFirst().joined(separator: " ") : "{}"
            return .success(.webmcpCall(tabID: explicitTabID, tool: tool, inputJSON: json))
        case "focus":
            return .success(.focus(tabID: explicitTabID))
        case "close":
            return .success(.close(tabID: explicitTabID))
        case "detach":
            return .success(.detach(tabID: explicitTabID))
        default:
            return .failure(CommandParser.invalid("Unknown tab command “\(sub)”."))
        }
    }

    private static func parseOpenTab(_ args: [String]) -> Result<BrowserAction, Problem> {
        var words = args
        guard !words.isEmpty else {
            return .failure(
                CommandParser.invalid("`tab new` needs a URL. Example: computer tab new https://sheets.new"))
        }
        let url = words.removeFirst()
        var profile: String?
        var foreground = false
        while !words.isEmpty {
            let flag = words.removeFirst()
            switch flag {
            case "--profile":
                guard let name = words.first else {
                    return .failure(CommandParser.invalid("`--profile` needs a profile name."))
                }
                profile = name
                words.removeFirst()
            case "--foreground":
                foreground = true
            default:
                return .failure(
                    CommandParser.invalid("`tab new` takes --profile <name> and --foreground, not “\(flag)”."))
            }
        }
        return .success(.openTab(url: url, profile: profile, foreground: foreground))
    }

    private static func parseClick(tabID: Int?, args: [String]) -> Result<BrowserAction, Problem> {
        var words = args
        guard !words.isEmpty else { return .failure(CommandParser.invalid("`tab click` needs `<id|x,y>`.")) }
        let target: Target
        switch parseTarget(words.removeFirst()) {
        case .success(let parsed): target = parsed
        case .failure(let problem): return .failure(problem)
        }
        var button = Click.Button.left
        var count = 1
        var modifiers: [KeyModifier] = []
        while !words.isEmpty {
            let opt = words.removeFirst()
            switch opt {
            case "--right": button = .right
            case "--middle": button = .middle
            case "--double": count = 2
            case "--count":
                guard let value = words.first.flatMap(Int.init), (1...3).contains(value) else {
                    return .failure(CommandParser.invalid("`--count` takes 1, 2 or 3."))
                }
                count = value
                words.removeFirst()
            case "--with":
                guard let keys = words.first else {
                    return .failure(CommandParser.invalid("`--with` needs modifiers such as super or shift."))
                }
                words.removeFirst()
                for name in keys.split(separator: "+").map(String.init) {
                    guard let mod = KeyNames.modifier(name) else {
                        return .failure(CommandParser.invalid("“\(name)” is not a valid modifier."))
                    }
                    modifiers.append(mod)
                }
            default:
                return .failure(CommandParser.invalid("Unknown click option “\(opt)”."))
            }
        }
        return .success(
            .click(tabID: tabID, target: target, options: Click(button: button, count: count, modifiers: modifiers)))
    }

    private static func parseScroll(tabID: Int?, args: [String]) -> Result<BrowserAction, Problem> {
        guard args.count == 2 || args.count == 3 else {
            return .failure(CommandParser.invalid("`tab scroll` needs `<id|x,y> <up|down|left|right> [pages]`."))
        }
        guard let direction = ScrollDirection(rawValue: args[1].lowercased()) else {
            return .failure(CommandParser.invalid("Scroll direction must be up, down, left or right."))
        }
        var pages = 1
        if args.count == 3 {
            guard let n = Int(args[2]), (1...20).contains(n) else {
                return .failure(CommandParser.invalid("Scroll pages must be between 1 and 20."))
            }
            pages = n
        }
        switch parseTarget(args[0]) {
        case .failure(let problem): return .failure(problem)
        case .success(let target):
            return .success(.scroll(tabID: tabID, target: target, direction: direction, pages: pages))
        }
    }

    private static func parseTarget(_ raw: String) -> Result<Target, Problem> {
        if let id = Int(raw) { return .success(.element(id: ElementID(id))) }
        if let pt = parsePoint(raw) { return .success(.point(at: pt)) }
        return .failure(CommandParser.invalid("Target “\(raw)” must be an element ID or x,y coordinates."))
    }

    private static func parsePoint(_ raw: String) -> ScreenshotPoint? {
        let parts = raw.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2, let x = Double(parts[0]), let y = Double(parts[1]) else { return nil }
        return ScreenshotPoint(x: x, y: y)
    }
}
