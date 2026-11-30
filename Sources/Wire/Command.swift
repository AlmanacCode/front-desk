// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// One command, parsed: a read or an action on an app. The CLI turns each line an agent types into
/// one of these; the host runs them in order.
public enum Command: Sendable, Equatable, Codable {
    /// `app <name>`: choose the app, opening it in the background if needed, and print its window.
    case app(name: String)
    /// `apps`: running and recently used apps.
    case apps
    /// `open <url>`: open a web page in a new window of the person's Chrome, behind their app, through
    /// Front Desk's Chrome extension, and choose that window.
    case open(url: String)
    /// `window <title>`: switch to another window of the current app.
    case window(title: String)
    /// `state [--full] [--screenshot]`.
    case state(full: Bool, screenshot: Bool)
    /// `find <words>`: the elements whose line has every word.
    case find(words: String)
    /// `screenshot [--out <file>]`.
    case screenshot(file: String?)
    /// `click <id|x,y> [--right] [--double] [--count n] [--with keys]`.
    case click(target: Target, options: Click)
    /// `set <id> <text>`: write a settable element's value directly.
    case set(id: ElementID, text: String)
    /// `type <text>`: keystrokes to the focused element.
    case type(text: String)
    /// `paste <text>`: inserted at the caret exactly, never through the clipboard.
    case paste(text: String)
    /// `key <keys>`: one or more key chords, pressed in turn.
    case key(chords: [KeyChord])
    /// `scroll <id|x,y> <direction> [pages]`.
    case scroll(target: Target, direction: ScrollDirection, pages: Int)
    /// `drag <x,y> <x,y>`.
    case drag(from: ScreenshotPoint, to: ScreenshotPoint)
    /// `select <id> <text>`: select text inside a text element, or put the insertion point next to it.
    case select(id: ElementID, text: String, selection: Selection)
    /// `action <id> <name>`: one of the element's secondary actions.
    case action(id: ElementID, name: String)
    /// `menu <item> > <item> …`: a menu bar item of the current app.
    case menu(path: [String])
    /// `wait [ask] [--for duration]`: waits for the person to answer the session's open ask, then
    /// prints what changed. `seconds` is how long the agent's shell lets it wait, when it says.
    case wait(ask: String?, seconds: Int?)
    /// `ask <reason> [--until-gone id] <words>`: asks the person to do a step in the current window
    /// and waits like `wait`. Done once the element `untilGone` names is gone, when one is given.
    case ask(reason: AskReason, untilGone: ElementID?, words: String)

    /// Whether the command changes the app, as opposed to reading it.
    public var acts: Bool {
        switch self {
        case .app, .apps, .window, .state, .find, .screenshot, .wait, .ask: false
        case .open, .click, .set, .type, .paste, .key, .scroll, .drag, .select, .action, .menu: true
        }
    }
}

extension Command {
    /// `wait` and `ask` stand alone: a call that waits for the person holds no batch around it.
    public var waitsForPerson: Bool {
        switch self {
        case .wait, .ask: true
        default: false
        }
    }
}

/// One line of a call (a batch line, or the one command of a single call): the command and the text the agent typed for it, which outputs and
/// Problems quote back.
public struct BatchLine: Sendable, Equatable, Codable {
    public let text: String
    public let command: Command

    public init(text: String, command: Command) {
        self.text = text
        self.command = command
    }
}

/// The number that starts an element's line. Unique for a whole conversation, so it also says
/// which app and window the element belongs to.
public struct ElementID: Sendable, Hashable, Comparable, Codable, CustomStringConvertible {
    public let rawValue: Int

    public init(_ rawValue: Int) {
        self.rawValue = rawValue
    }

    public var description: String { String(rawValue) }

    public static func < (lhs: ElementID, rhs: ElementID) -> Bool { lhs.rawValue < rhs.rawValue }

    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(Int.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// A pixel in the latest screenshot of a window, from its top left.
public struct ScreenshotPoint: Sendable, Equatable, Codable, CustomStringConvertible {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public var description: String { "\(Self.format(x)),\(Self.format(y))" }

    private static func format(_ value: Double) -> String {
        Int(exactly: value).map(String.init) ?? String(value)
    }
}

/// What a click or scroll aims at.
public enum Target: Sendable, Equatable, Codable {
    case element(id: ElementID)
    case point(at: ScreenshotPoint)
}

public struct Click: Sendable, Equatable, Codable {
    public enum Button: String, Sendable, Codable {
        case left
        case right
        case middle
    }

    public let button: Button
    /// 1 for a click, 2 for a double click.
    public let count: Int
    /// Held down for the whole click.
    public let modifiers: [KeyModifier]

    public init(button: Button = .left, count: Int = 1, modifiers: [KeyModifier] = []) {
        self.button = button
        self.count = count
        self.modifiers = modifiers
    }
}

public enum ScrollDirection: String, Sendable, Codable, CaseIterable {
    case up
    case down
    case left
    case right
}

/// Where `select` leaves the selection: on the text, or as an insertion point before or after it.
/// `prefix` and `suffix` tell apart several occurrences of the same text.
public struct Selection: Sendable, Equatable, Codable {
    public enum Placement: String, Sendable, Codable {
        case text
        case before
        case after
    }

    public let placement: Placement
    public let prefix: String?
    public let suffix: String?

    public init(placement: Placement = .text, prefix: String? = nil, suffix: String? = nil) {
        self.placement = placement
        self.prefix = prefix
        self.suffix = suffix
    }
}
