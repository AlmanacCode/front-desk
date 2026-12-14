// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Wire

extension BrowserCommand {
    static func parseParallel(_ args: [String]) -> Result<BrowserAction, Problem> {
        var words = args
        var profile: String?
        if words.count >= 2, words[0] == "--profile" {
            profile = words[1]
            words.removeFirst(2)
        } else if words.count >= 2, words[words.count - 2] == "--profile" {
            profile = words.last
            words.removeLast(2)
        }
        let json = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !json.isEmpty else {
            return .failure(
                CommandParser.invalid(
                    "`parallel` needs a JSON array of tab tasks, e.g. computer parallel '[{\"url\":\"https://example.com\"}]'."
                ))
        }
        return .success(.parallel(profile: profile, tasksJSON: json))
    }

    static func parseSkill(_ args: [String]) -> Result<BrowserAction, Problem> {
        guard let op = args.first else {
            return .failure(CommandParser.invalid("`skill` needs list, save, run, or delete."))
        }
        let rest = Array(args.dropFirst())
        switch op {
        case "list":
            guard rest.isEmpty else {
                return .failure(CommandParser.invalid("`skill list` takes no arguments."))
            }
            return .success(.skill(op: "list", name: nil, payloadJSON: nil))
        case "delete":
            guard rest.count == 1 else {
                return .failure(CommandParser.invalid("`skill delete` needs `<name>`."))
            }
            return .success(.skill(op: "delete", name: rest[0], payloadJSON: nil))
        case "save":
            guard rest.count >= 2 else {
                return .failure(CommandParser.invalid("`skill save` needs `<name> <spec-json>`."))
            }
            return .success(.skill(op: "save", name: rest[0], payloadJSON: rest.dropFirst().joined(separator: " ")))
        case "run":
            guard !rest.isEmpty else {
                return .failure(CommandParser.invalid("`skill run` needs `<name> [params-json]`."))
            }
            let payload = rest.count > 1 ? rest.dropFirst().joined(separator: " ") : nil
            return .success(.skill(op: "run", name: rest[0], payloadJSON: payload))
        default:
            return .failure(CommandParser.invalid("Unknown skill command “\(op)”."))
        }
    }

    static func parseJev(_ args: [String]) -> Result<BrowserAction, Problem> {
        guard let op = args.first else {
            return .failure(CommandParser.invalid("`jev` needs status, enable, disable, choose, verify, or locate."))
        }
        let rest = Array(args.dropFirst())
        switch op {
        case "status", "disable":
            return .success(.jev(op: op, payloadJSON: "{}"))
        case "enable":
            if let key = rest.first, !key.isEmpty {
                let encoded = encodeJSON(.object(["apiKey": .string(key)]))
                return .success(.jev(op: "enable", payloadJSON: encoded))
            }
            return .success(.jev(op: "enable", payloadJSON: "{}"))
        case "choose", "verify", "locate":
            guard !rest.isEmpty else {
                return .failure(CommandParser.invalid("`jev \(op)` needs a JSON payload."))
            }
            return .success(.jev(op: op, payloadJSON: rest.joined(separator: " ")))
        default:
            return .failure(CommandParser.invalid("Unknown jev command “\(op)”."))
        }
    }

    static func parseTabRun(tabID: Int?, args: [String]) -> Result<BrowserAction, Problem> {
        var words = args
        var url: String?
        var profile: String?
        var foreground = false
        var closeAfter = false
        var jsonParts: [String] = []

        while !words.isEmpty {
            let token = words.removeFirst()
            switch token {
            case "--url":
                guard let value = words.first else {
                    return .failure(CommandParser.invalid("`--url` needs a URL."))
                }
                url = value
                words.removeFirst()
            case "--profile":
                guard let value = words.first else {
                    return .failure(CommandParser.invalid("`--profile` needs a profile name."))
                }
                profile = value
                words.removeFirst()
            case "--foreground":
                foreground = true
            case "--close":
                closeAfter = true
            default:
                jsonParts.append(token)
            }
        }

        let rawJSON = jsonParts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawJSON.isEmpty else {
            return .failure(
                CommandParser.invalid("`tab run` needs a JSON array of steps or a spec object `{url, steps, close}`."))
        }
        if rawJSON.hasPrefix("{") {
            do {
                let decoded = try WireCoding.decode(JSONValue.self, from: Data(rawJSON.utf8))
                if case .object(let obj) = decoded {
                    let specURL = url ?? obj["url"]?.stringValue
                    let specProfile = profile ?? obj["profile"]?.stringValue
                    let specForeground = foreground || (obj["foreground"]?.boolValue ?? false)
                    let specClose =
                        closeAfter || (obj["close"]?.boolValue ?? obj["closeAfter"]?.boolValue ?? false)
                    var specTabID = tabID
                    if let raw = obj["tabId"] {
                        guard let id = BrowserAction.tabID(from: raw), tabID == nil || tabID == id else {
                            return .failure(CommandParser.invalid("Use one valid tab ID. No steps ran."))
                        }
                        specTabID = id
                    }
                    if let raw = obj["profile"], raw.stringValue == nil || raw.stringValue != specProfile {
                        return .failure(CommandParser.invalid("Use one browser profile. No steps ran."))
                    }
                    let stepsValue = obj["steps"] ?? .array([])
                    return .success(
                        .transaction(
                            tabID: specTabID, profile: specProfile, url: specURL, foreground: specForeground,
                            closeAfter: specClose, stepsJSON: encodeJSON(stepsValue)))
                }
            } catch {
                return .failure(CommandParser.invalid("`tab run` spec must be valid JSON."))
            }
        }
        return .success(
            .transaction(
                tabID: tabID, profile: profile, url: url, foreground: foreground, closeAfter: closeAfter,
                stepsJSON: rawJSON))
    }

    static func parseTabRead(tabID: Int?, args: [String]) -> Result<BrowserAction, Problem> {
        if args.isEmpty {
            return .success(.read(tabID: tabID, what: "affordances", selector: nil))
        }
        if args.count >= 2, args[0] == "--selector" {
            return .success(.read(tabID: tabID, what: "selector", selector: args.dropFirst().joined(separator: " ")))
        }
        let what = args[0]
        let standard = ["affordances", "headings", "list", "links", "text", "title"]
        if standard.contains(what.lowercased()) {
            return .success(.read(tabID: tabID, what: what.lowercased(), selector: nil))
        }
        return .success(.read(tabID: tabID, what: "selector", selector: args.joined(separator: " ")))
    }

    static func parseTabFetch(tabID: Int?, args: [String]) -> Result<BrowserAction, Problem> {
        var words = args
        guard !words.isEmpty else {
            return .failure(CommandParser.invalid("`tab fetch` needs `<url> [--method POST] [--body ...]`."))
        }
        let url = words.removeFirst()
        var method = "GET"
        var body: String?
        var headersJSON: String?
        while !words.isEmpty {
            let flag = words.removeFirst()
            switch flag {
            case "--method":
                guard let value = words.first else {
                    return .failure(CommandParser.invalid("`--method` needs an HTTP method."))
                }
                method = value.uppercased()
                words.removeFirst()
            case "--body":
                guard let value = words.first else {
                    return .failure(CommandParser.invalid("`--body` needs a request body."))
                }
                body = value
                words.removeFirst()
            case "--headers":
                guard let value = words.first else {
                    return .failure(CommandParser.invalid("`--headers` needs a JSON object."))
                }
                headersJSON = value
                words.removeFirst()
            default:
                return .failure(CommandParser.invalid("Unknown `tab fetch` option “\(flag)”."))
            }
        }
        return .success(.fetch(tabID: tabID, url: url, method: method, body: body, headersJSON: headersJSON))
    }

    static func singleStepTransaction(tabID: Int?, step: JSONValue) -> BrowserAction {
        .transaction(
            tabID: tabID, profile: nil, url: nil, foreground: false, closeAfter: false,
            stepsJSON: encodeJSON(.array([step])))
    }

    static func encodeJSON(_ value: JSONValue) -> String {
        do {
            let data = try WireCoding.encodeLine(value)
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        } catch {
            return "{}"
        }
    }
}
