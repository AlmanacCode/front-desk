// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import JavaScriptCore
import Wire

/// The session's JavaScript: one context whose variables live as long as this runner, and the
/// evaluation of each piece of code in it. A `JSContext` starts with the language alone: no
/// `require`, `import`, `fetch`, timers, files or processes. The prelude adds `computer`,
/// `ComputerError` and `console`, and nothing else.
final class ScriptContext {
    private let context: JSContext
    private let rewrite: CodeRewrite
    private let bridge: ScriptBridge
    /// The prelude's functions for settling an evaluation and reading how it ended.
    private let hooks: JSValue

    init(channel: RunnerChannel) {
        let machine: JSVirtualMachine = JSVirtualMachine()
        context = JSContext(virtualMachine: machine)
        rewrite = CodeRewrite(in: machine)
        bridge = ScriptBridge(channel: channel)
        let bridge = bridge
        let call: @convention(block) (String, String, String) -> String = { method, app, arguments in
            bridge.answer(method, app: app, arguments: arguments)
        }
        let write: @convention(block) (String) -> Void = { text in bridge.console(text) }
        let prelude = context.evaluateScript(Prelude.source, withSourceURL: URL(string: "computer-js-prelude"))
        hooks =
            prelude?.call(withArguments: [
                JSValue(object: unsafeBitCast(call, to: AnyObject.self), in: context) as Any,
                JSValue(object: unsafeBitCast(write, to: AnyObject.self), in: context) as Any,
                Prelude.codeURL,
            ]) ?? JSValue(undefinedIn: context)
    }

    /// Runs `code` once, to its end or its first uncaught error.
    func evaluate(_ code: String) -> ScriptEnding {
        bridge.begin()
        let rewritten: String
        switch rewrite(code) {
        case .syntax(let message, let line):
            return ScriptEnding(failure: failure(.syntax(message: message), line: line, in: code))
        case .code(let text):
            rewritten = text
        }
        context.exception = nil
        let promise = context.evaluateScript(rewritten, withSourceURL: URL(string: Prelude.codeURL))
        if let exception = context.exception {
            // JavaScriptCore refused what the parser accepted: still a syntax error to the agent.
            context.exception = nil
            let described = decode(Outcome.Failure.self, hooks.invokeMethod("describe", withArguments: [exception]))
            let message = (described?.thrown ?? "SyntaxError").replacingOccurrences(of: "SyntaxError: ", with: "")
            return ScriptEnding(failure: failure(.syntax(message: message), line: described?.line, in: code))
        }
        hooks.invokeMethod("settle", withArguments: [promise as Any])
        guard let outcome = decode(Outcome.self, hooks.invokeMethod("outcome", withArguments: [])) else {
            return ScriptEnding(
                failure: failure(.thrown(description: "a value that could not be read"), line: 0, in: code))
        }
        if outcome.unsettled == true { return ScriptEnding(failure: failure(.unsettled, line: 0, in: code)) }
        if let thrown = outcome.failure {
            let cause: ScriptFailure.Cause =
                thrown.problem.flatMap(bridge.problem).map { .problem(problem: $0) }
                ?? .thrown(description: thrown.thrown ?? "an error")
            return ScriptEnding(failure: failure(cause, line: thrown.line, in: code))
        }
        return ScriptEnding(value: Self.value(outcome.json), valueText: outcome.text)
    }

    /// What the prelude's `outcome()` returns.
    private struct Outcome: Decodable {
        let unsettled: Bool?
        let failure: Failure?
        /// The final value as JSON text, and as it prints.
        let json: String?
        let text: String?

        struct Failure: Decodable {
            /// The key of the call's Problem, for an uncaught call failure.
            let problem: Int?
            let thrown: String?
            let line: Int?
        }
    }

    private func decode<Value: Decodable>(_ type: Value.Type, _ value: JSValue?) -> Value? {
        guard let text = value?.toString() else { return nil }
        do {
            return try JSONDecoder().decode(type, from: Data(text.utf8))
        } catch {
            return nil
        }
    }

    /// Where the code stopped; the prelude and acorn say 0 for a line they do not know.
    private func failure(_ cause: ScriptFailure.Cause, line: Int?, in code: String) -> ScriptFailure {
        let lines = code.split(separator: "\n", omittingEmptySubsequences: false)
        guard let line, line > 0, line <= lines.count else {
            return ScriptFailure(cause: cause, line: nil, source: nil)
        }
        let text = lines[line - 1].trimmingCharacters(in: .whitespaces)
        let source = text.count > Self.sourceCharacters ? String(text.prefix(Self.sourceCharacters)) + "…" : text
        return ScriptFailure(cause: cause, line: line, source: source)
    }

    /// The failing line is quoted up to this length: enough to recognise it.
    private static let sourceCharacters = 160

    /// The final value for `--json`. A value larger than the console's limit is left out; its
    /// printed text still goes through the output's own size budget.
    private static func value(_ json: String?) -> JSONValue? {
        guard let json, json.utf8.count <= ScriptBridge.printLimit else { return nil }
        do {
            return try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        } catch {
            return nil
        }
    }
}
