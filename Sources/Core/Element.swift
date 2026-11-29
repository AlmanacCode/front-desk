// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// One element of a window as the engine read it, with its children: what state text is rendered
/// from. Field names follow the macOS accessibility attributes they come from.
public struct Element: Sendable, Equatable {
    /// The same element across reads: equal identities mean the same accessibility element.
    public var identity: ElementIdentity?
    /// How the engine addresses the element in the read it came from; absent for display-only rows,
    /// which no action can target.
    public var locator: ElementLocator?
    /// The raw role (`AXButton`), for rules; `roleDescription` is what agents read.
    public var role: String
    public var subrole: String?
    public var roleDescription: String?
    public var title: String?
    public var description: String?
    public var value: String?
    public var valueType: ValueType?
    public var valueDescription: String?
    public var help: String?
    public var placeholder: String?
    public var identifier: String?
    public var url: String?
    /// Absent when the engine did not say.
    public var settable: Bool?
    public var enabled: Bool?
    /// Present when the element can be selected.
    public var selected: Bool?
    /// Present when the element can be expanded.
    public var expanded: Bool?
    public var focused: Bool
    /// Raw accessibility action names (`AXPress`, `AXRaise`); the line shows the secondary ones.
    public var actions: [String]
    /// Screen points, top-left origin.
    public var frame: Rect?
    public var children: [Element]
    /// Direct children skipped by the list preview.
    public var omittedChildren: Int

    public init(
        role: String,
        identity: ElementIdentity? = nil,
        locator: ElementLocator? = nil,
        subrole: String? = nil,
        roleDescription: String? = nil,
        title: String? = nil,
        description: String? = nil,
        value: String? = nil,
        valueType: ValueType? = nil,
        valueDescription: String? = nil,
        help: String? = nil,
        placeholder: String? = nil,
        identifier: String? = nil,
        url: String? = nil,
        settable: Bool? = nil,
        enabled: Bool? = nil,
        selected: Bool? = nil,
        expanded: Bool? = nil,
        focused: Bool = false,
        actions: [String] = [],
        frame: Rect? = nil,
        children: [Element] = [],
        omittedChildren: Int = 0
    ) {
        self.role = role
        self.identity = identity
        self.locator = locator
        self.subrole = subrole
        self.roleDescription = roleDescription
        self.title = title
        self.description = description
        self.value = value
        self.valueType = valueType
        self.valueDescription = valueDescription
        self.help = help
        self.placeholder = placeholder
        self.identifier = identifier
        self.url = url
        self.settable = settable
        self.enabled = enabled
        self.selected = selected
        self.expanded = expanded
        self.focused = focused
        self.actions = actions
        self.frame = frame
        self.children = children
        self.omittedChildren = omittedChildren
    }

    /// The kinds of value macOS reports, as state text names them.
    public enum ValueType: String, Sendable {
        case string
        case integer
        case float
        case boolean
    }
}

/// An engine's identity for an element, stable across reads within one `lineage`. Opaque: Core only
/// compares identities.
public struct ElementIdentity: Sendable, Hashable {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }
}

/// How the engine addresses an element for an action, valid until the next read of its window.
/// Opaque: Core stores and returns it.
public struct ElementLocator: Sendable, Hashable {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }
}

public struct Rect: Sendable, Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var center: (x: Double, y: Double) { (x + width / 2, y + height / 2) }
}

/// One window an agent works in.
public struct Window: Sendable, Hashable {
    public let pid: Int32
    /// The window server's number for it.
    public let number: Int
    public let title: String
    /// Screen points; absent when the window server does not say.
    public let frame: Rect?

    /// A window without a title has an empty one, as macOS reports it.
    public init(pid: Int32, number: Int, title: String?, frame: Rect? = nil) {
        self.pid = pid
        self.number = number
        self.title = title ?? Self.untitled
        self.frame = frame
    }

    /// Windows are the same window when the window server number and owner match; titles change.
    public static let untitled = String()

    public static func == (lhs: Window, rhs: Window) -> Bool {
        lhs.pid == rhs.pid && lhs.number == rhs.number
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(pid)
        hasher.combine(number)
    }
}

/// One read of a window's elements.
public struct WindowRead: Sendable, Equatable {
    public let window: Window
    public let appName: String
    /// The window element, and any other top-level element of the window.
    public let roots: [Element]
    /// Identities compare only within one lineage: a restarted engine numbers elements afresh.
    public let lineage: String
    /// False when the engine stopped walking early (its time or element budget ran out).
    public let complete: Bool

    public init(window: Window, appName: String, roots: [Element], lineage: String, complete: Bool = true) {
        self.window = window
        self.appName = appName
        self.roots = roots
        self.lineage = lineage
        self.complete = complete
    }
}

/// The focus and selection the host reads from an app itself, at the moment of an output.
public struct FocusReading: Sendable, Equatable {
    /// Role and frame of the focused element, matched to a line by both.
    public let focused: (role: String, frame: Rect)?
    /// Value of a focused text field, read for input confirmation.
    public let value: String?
    /// Text the user selected in the focused element, if any.
    public let selectedText: String?
    /// Selected rows or children of the focused element.
    public let selected: [(role: String, frame: Rect)]

    public init(
        focused: (role: String, frame: Rect)?, selectedText: String?, selected: [(role: String, frame: Rect)],
        value: String? = nil
    ) {
        self.focused = focused
        self.selectedText = selectedText
        self.value = value
        self.selected = selected
    }

    public static let none = FocusReading(focused: nil, selectedText: nil, selected: [])

    public static func == (lhs: FocusReading, rhs: FocusReading) -> Bool {
        lhs.focused?.role == rhs.focused?.role && lhs.focused?.frame == rhs.focused?.frame
            && lhs.value == rhs.value && lhs.selectedText == rhs.selectedText
            && lhs.selected.map(\.role) == rhs.selected.map(\.role)
            && lhs.selected.map(\.frame) == rhs.selected.map(\.frame)
    }
}

extension ElementID {
    /// Element IDs as an agent reads them in a removal summary: `3-5, 9`.
    public static func ranges(_ ids: [ElementID]) -> String {
        var parts: [String] = []
        var start: Int?
        var previous: Int?
        for id in ids.map(\.rawValue).sorted() {
            if let last = previous, id == last + 1 {
                previous = id
                continue
            }
            if let first = start, let last = previous { parts.append(first == last ? "\(first)" : "\(first)-\(last)") }
            start = id
            previous = id
        }
        if let first = start, let last = previous { parts.append(first == last ? "\(first)" : "\(first)-\(last)") }
        return parts.joined(separator: ", ")
    }
}
