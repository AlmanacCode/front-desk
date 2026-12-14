// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// What the host writes to a code-mode runner, one per line on the socket the runner inherits as
/// fd 3. The exchange is strictly in turn: the host sends `evaluate`, then answers each `call` the
/// runner makes, until the runner says `finished`. The runner never names a session, so code can
/// act only for the conversation whose runner it is.
public enum ToRunner: Sendable, Equatable, Codable {
    /// Run this code once, to its end or its first uncaught error.
    case evaluate(code: String)
    /// The answer to the runner's latest `call`.
    case answer(answer: ScriptAnswer)
}

/// What a runner writes to the host.
public enum FromRunner: Sendable, Equatable, Codable {
    /// A function of the `computer` object was called; the runner waits for the answer.
    case call(call: ScriptCall)
    /// Text the code printed with `console.log`, in order with what calls print.
    case console(text: String)
    case finished(ending: ScriptEnding)
}

/// One call from code: which app object it was made on, and what it asks for.
public struct ScriptCall: Sendable, Equatable, Codable {
    /// Nil for the functions of `computer` itself.
    public let app: ScriptApp?
    public let operation: ScriptOperation

    public init(app: ScriptApp?, operation: ScriptOperation) {
        self.app = app
        self.operation = operation
    }
}

public enum ScriptOperation: Sendable, Equatable, Codable {
    /// A command, run as its command line runs it. `emit: false` returns what it would print
    /// without printing it, and then the agent has not seen it.
    case command(command: Command, emit: Bool)
    /// `computer.apps()`.
    case apps
    case pdf(PDFOptions)
    /// A JPEG returned as bytes to code and, when emitted, to the tool client.
    case capture(emit: Bool)
    /// Type or press a key on the particular element, without clicking it first.
    case targeted(command: Command, id: ElementID)
    /// `app.find(words)`: every matching element, without its parents or children.
    case find(words: String)
    /// `app.waitFor(words)`: read again until the current window contains a match.
    case waitFor(words: String)
    /// `app.elements()`.
    case elements
    /// Native tabs outside page content.
    case tabStrip
    /// `app.windows()`.
    case windows
    case windowHandles
    /// `computer.end()`.
    case end
    /// `computer.browsers()`, `computer.tabs()`, `computer.tab(...)`, and `tab.*` calls.
    case browser(action: BrowserAction, emit: Bool, profileKey: String? = nil)
}

public enum ScriptAnswer: Sendable, Equatable, Codable {
    /// `printed`: the call printed this value's text, so the runner never prints it again.
    case done(value: ScriptValue, printed: Bool)
    case failed(problem: Problem)
}

public enum ScriptValue: Sendable, Equatable, Codable {
    case none
    case text(text: String)
    case app(app: ScriptApp)
    case apps(apps: [ScriptAppInfo])
    case elements(elements: [ScriptElement])
    case titles(titles: [String])
    case screenshot(file: ScreenshotFile)
    case image(jpeg: String)
    case json(value: JSONValue, text: String)
}

/// An emitted screenshot, with bytes for MCP and a cache path for shell callers.
public struct ScriptImage: Sendable, Equatable, Codable {
    public let file: ScreenshotFile
    public let jpeg: String

    public init(file: ScreenshotFile, jpeg: String) {
        self.file = file
        self.jpeg = jpeg
    }
}

/// An app object's identity. Field names are the JavaScript API's.
public struct ScriptApp: Sendable, Equatable, Codable {
    public let pid: Int32
    public let name: String
    /// `ScriptElement.absent` for an app without one.
    public let bundleId: String

    /// Only an explicit window selection pins the handle. An app name follows the process.
    public let windowNumber: Int?

    public init(pid: Int32, name: String, bundleId: String, windowNumber: Int? = nil) {
        self.windowNumber = windowNumber
        self.pid = pid
        self.name = name
        self.bundleId = bundleId
    }
}

/// `computer.apps()`: one app. Field names are the JavaScript API's.
public struct ScriptAppInfo: Sendable, Equatable, Codable {
    public let name: String
    public let bundleId: String
    public let running: Bool
    public let pid: Int32?
    public let windows: [String]
    public let `protected`: Bool

    public init(name: String, bundleId: String, running: Bool, pid: Int32? = nil, windows: [String], protected: Bool) {
        self.name = name
        self.bundleId = bundleId
        self.running = running
        self.pid = pid
        self.windows = windows
        self.protected = `protected`
    }
}

/// One element as code sees it: plain data from one read, so code can pick a field by its label
/// without parsing `line`. Field names are the JavaScript API's.
public struct ScriptElement: Sendable, Equatable, Codable {
    public let id: Int
    /// As state text prints it: "text field", "pop up button".
    public let role: String
    public let title: String
    public let description: String
    public let value: String
    public let placeholder: String
    public let help: String
    public let identifier: String?
    public let settable: Bool
    public let states: [String]
    /// Its secondary actions, by the names `action` takes.
    public let actions: [String]
    /// The parent's ID; nil for the window.
    public let parent: Int?
    public let depth: Int
    /// Its line in state text, without indentation or diff mark.
    public let line: String

    /// How code reads an attribute the element (or app) does not have: an empty string, so code
    /// can test `if (element.title)` without checking for null first.
    public static let absent = String()

    public init(
        id: Int, role: String, title: String, description: String, value: String, placeholder: String, help: String,
        settable: Bool, states: [String], actions: [String], parent: Int?, depth: Int, line: String,
        identifier: String? = nil
    ) {
        self.id = id
        self.role = role
        self.title = title
        self.description = description
        self.value = value
        self.placeholder = placeholder
        self.help = help
        self.identifier = identifier
        self.settable = settable
        self.states = states
        self.actions = actions
        self.parent = parent
        self.depth = depth
        self.line = line
    }
}

/// How an evaluation ended.
public struct ScriptEnding: Sendable, Equatable, Codable {
    /// The final expression's value as JSON; nil when it had none, or it was `undefined`.
    public let value: JSONValue?
    /// How that value prints; nil when there is nothing to print, or a call already printed it.
    public let valueText: String?
    /// Why the code stopped before its end.
    public let failure: ScriptFailure?

    public init(value: JSONValue? = nil, valueText: String? = nil, failure: ScriptFailure? = nil) {
        self.value = value
        self.valueText = valueText
        self.failure = failure
    }
}

/// Where and why code stopped.
public struct ScriptFailure: Sendable, Equatable, Codable {
    public let cause: Cause
    /// The line of the agent's code where it stopped, counted from 1, and that line's text.
    public let line: Int?
    public let source: String?

    public init(cause: Cause, line: Int?, source: String?) {
        self.cause = cause
        self.line = line
        self.source = source
    }

    public enum Cause: Sendable, Equatable, Codable {
        /// A call failed and the code did not catch it.
        case problem(problem: Problem)
        /// The code threw something that is not a call's failure: `TypeError: x is not a function`.
        case thrown(description: String)
        /// The code does not parse.
        case syntax(message: String)
        /// The code awaited a promise that nothing can settle.
        case unsettled
    }
}
