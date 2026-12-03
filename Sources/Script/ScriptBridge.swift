// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Wire

/// The two native functions behind the prelude: a call goes to the host and its answer comes back
/// as JSON; console text goes to the host as it is printed. Every function blocks until the host
/// answers, which is what makes the `computer` object synchronous.
final class ScriptBridge {
    private let channel: RunnerChannel
    /// The Problems of calls that failed, by the key their `ComputerError` carries, so an uncaught
    /// one reaches the agent exactly as the host sent it. Only the newest are kept: code that
    /// catches failures in a loop must not grow this without end.
    private var problems: [Int: Problem] = [:]
    private var nextKey = 0
    private var printedBytes = 0

    init(channel: RunnerChannel) {
        self.channel = channel
    }

    /// Console text kept per evaluation, and the largest final value sent back. A runaway
    /// `console.log` loop costs at most this much; the host's output budget cuts far earlier.
    static let printLimit = 1_000_000
    private static let keptProblems = 1_000

    func begin() {
        printedBytes = 0
    }

    func problem(_ key: Int) -> Problem? {
        problems[key]
    }

    func console(_ text: String) {
        guard printedBytes <= Self.printLimit else { return }
        printedBytes += text.utf8.count + 1
        if printedBytes > Self.printLimit {
            channel.send(.console(text: "Your code printed more than 1 MB; the rest of what it printed is left out."))
        } else {
            channel.send(.console(text: text))
        }
    }

    func answer(_ method: String, app appJSON: String, arguments argumentsJSON: String) -> String {
        let app = appJSON.isEmpty ? nil : decode(ScriptApp.self, appJSON)
        let arguments = decode([JSONValue].self, argumentsJSON) ?? []
        if app == nil && method == "timer" { return encode(failed: ScriptArguments.timer(arguments)) }
        switch ScriptArguments.operation(method, on: app, arguments) {
        case .failure(let problem):
            return encode(failed: problem)
        case .success(let operation):
            switch channel.ask(ScriptCall(app: app, operation: operation)) {
            case .failed(let problem): return encode(failed: problem)
            case .done(let value, let printed): return encode(Answer(value, printed: printed))
            }
        }
    }

    /// The JSON the prelude reads: one field naming what came back.
    private struct Answer: Encodable {
        var text: String?
        var printed: Bool?
        var app: ScriptApp?
        var apps: [ScriptAppInfo]?
        var elements: [ScriptElement]?
        var titles: [String]?
        var screenshot: ScreenshotFile?
        var jpeg: String?
        var data: JSONValue?
        var none: Bool?
        var error: Failure?

        init(_ value: ScriptValue, printed: Bool) {
            self.printed = printed
            switch value {
            case .none: none = true
            case .text(let text): self.text = text
            case .app(let app): self.app = app
            case .apps(let apps): self.apps = apps
            case .elements(let elements): self.elements = elements
            case .titles(let titles): self.titles = titles
            case .screenshot(let file): screenshot = file
            case .image(let jpeg): self.jpeg = jpeg
            case .json(let json, let text):
                self.data = json
                self.text = text
            }
        }

        init(error: Failure) {
            self.error = error
        }
    }

    private struct Failure: Encodable {
        let type: String
        let category: String
        let effect: String
        let detail: String
        let key: Int
    }

    private func encode(failed problem: Problem) -> String {
        let key = nextKey
        nextKey += 1
        problems[key] = problem
        problems[key - Self.keptProblems] = nil
        return encode(
            Answer(
                error: Failure(
                    type: problem.type.rawValue, category: problem.category.rawValue, effect: problem.effect.rawValue,
                    detail: problem.detail, key: key)))
    }

    private func encode(_ answer: Answer) -> String {
        do {
            return String(decoding: try JSONEncoder().encode(answer), as: UTF8.self)
        } catch {
            return #"{"none":true}"#
        }
    }

    private func decode<Value: Decodable>(_ type: Value.Type, _ text: String) -> Value? {
        do {
            return try JSONDecoder().decode(type, from: Data(text.utf8))
        } catch {
            return nil
        }
    }
}
