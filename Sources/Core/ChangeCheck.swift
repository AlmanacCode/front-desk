// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// How an input finds its place in a window. It decides which changes since the agent's last
/// output can make the input land somewhere the agent did not choose.
public enum InputKind: Sendable, Equatable {
    /// A point from a screenshot: a click, drag or scroll at x,y.
    case point
    /// An element named by ID. `writes` when text or keys go into it (set, type or keys at it).
    case element(ElementID, writes: Bool)
    /// Keys or text for the element that has the keyboard focus.
    case keyboard
    /// The app's menu bar, which acts on the app's front window.
    case menu
}

/// Who changed an app after the agent's last output, as far as Front Desk can tell.
public enum ChangeActor: Sendable, Equatable {
    /// The person clicked, scrolled or typed in the app; `typing` when their last input was a key.
    case person(typing: Bool)
    /// No input from the person was seen: the app changed by itself (new messages, timers, a page
    /// that finished loading), or another agent used it while this session had let it go.
    case app
}

/// Why an input did not run on an app that changed after the agent's last output.
public enum AppChange: Sendable, Equatable {
    /// There is no picture to compare: the agent's last answer was cut off, or the window it saw
    /// is gone.
    case unseen
    /// The person used the app after this call had already sent input to it.
    case byPerson
    /// The window shows another page or document.
    case navigated(byPerson: Bool)
    /// The window moved or changed size, so a point from a screenshot lands somewhere else.
    case windowMoved
    /// The person changed the window, so a point from a screenshot may land on something else.
    case pointStale
    /// The person changed the element the input names.
    case element(ElementID)
    /// The person typed in the field the input writes to. Their text stays.
    case draft(ElementID)
    /// Another element has the keyboard focus than the one the agent last saw.
    case focusMoved(byPerson: Bool)
}

/// Decides whether an input can still run on a window that changed after the agent's last
/// output. The agent's picture is out of date only where something changed, so an input runs
/// unless the change is in the part it depends on. Content that changes by itself (new messages,
/// a timer, a live list) never stops an input. A change by the person stops it when it touches
/// the input's own element, field or focus. Pure, so each rule is tested with chosen trees.
public enum ChangeCheck {
    /// What changed between the agent's last output and a read made now.
    public struct Changes: Sendable, Equatable {
        public let changed: [ElementID]
        public let added: [ElementID]
        public let removed: [ElementID]

        public var isEmpty: Bool { changed.isEmpty && added.isEmpty && removed.isEmpty }
    }

    /// - Parameters:
    ///   - saw: what the agent last saw of the window.
    ///   - now: the window read just before the input.
    ///   - focused: the element with the keyboard focus now, for keyboard input.
    public static func clash(
        _ kind: InputKind, by actor: ChangeActor, saw: StateText.Baseline, now: Revision, focused: ElementID?
    ) -> AppChange? {
        let person = actor != .app
        // A page title can count new messages ("(3) Inbox"); only a person's change of title counts
        // as going to another document. A new address is another page, whoever opened it.
        // A bare AX window has no address until the app publishes its tree. With the same
        // title and frame and no person input, the first address is an observation, not a move.
        let treeAppeared =
            actor == .app && saw.texts.count <= 1 && saw.addresses.isEmpty
            && saw.title == now.window.title && saw.frame == frame(of: now)
        if (!treeAppeared && saw.addresses != now.addresses) || (person && saw.title != now.window.title) {
            return .navigated(byPerson: person)
        }
        switch kind {
        case .point:
            if saw.frame != frame(of: now) { return .windowMoved }
            if person && !changes(now, since: saw).isEmpty { return .pointStale }
        case .element(let id, let writes):
            // The same ID is the same element, so a change only the app made (a new count, a
            // timestamp) leaves the agent's choice intact.
            guard person, let before = saw.texts[id], let line = line(id, in: now), line.text != before else {
                return nil
            }
            return writes ? .draft(id) : .element(id)
        case .keyboard:
            // Whether a background app reports its focus can vary between reads, so without the
            // person's input only a focus that moved from one known element to another counts.
            if focused != saw.focused, person || (focused != nil && saw.focused != nil) {
                return .focusMoved(byPerson: person)
            }
            if person, let id = focused, let before = saw.texts[id], line(id, in: now)?.text != before {
                return .draft(id)
            }
        case .menu:
            break
        }
        return nil
    }

    /// The IDs whose line changed or that appeared, and the IDs the agent saw that are gone.
    public static func changes(_ now: Revision, since saw: StateText.Baseline) -> Changes {
        var changed: [ElementID] = []
        var added: [ElementID] = []
        for line in now.lines {
            if let before = saw.texts[line.id] {
                if before != line.text { changed.append(line.id) }
            } else {
                added.append(line.id)
            }
        }
        let current = now.ids
        let removed = saw.texts.keys.filter { !current.contains($0) }.sorted()
        return Changes(changed: changed, added: added, removed: removed)
    }

    /// The window's frame as its own element reports it, else the window server's.
    static func frame(of revision: Revision) -> Rect? {
        revision.roots.first?.element.frame ?? revision.window.frame
    }

    private static func line(_ id: ElementID, in revision: Revision) -> Revision.Line? {
        revision.lines.first { $0.id == id }
    }
}
