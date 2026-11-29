// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Testing
import Wire

@testable import Core

/// A chat window: a channel list, a message list that grows by itself, a message box and a button.
/// Each test changes one thing between the agent's last output and the input, and checks whether
/// the input may still run.
private struct Chat {
    var title = "general"
    var address = "https://chat.example/general"
    var frame = Rect(x: 0, y: 0, width: 900, height: 700)
    var messages = ["Hi", "Lunch?"]
    var draft = ""
    var channels = ["general", "random"]
    var focus = "box"

    var read: WindowRead {
        func element(
            _ key: String, _ role: String, _ words: String, title: String? = nil, value: String? = nil
        )
            -> Element
        {
            Element(
                role: role, identity: ElementIdentity(key), locator: ElementLocator(key), roleDescription: words,
                title: title, value: value, settable: role == "AXTextArea" ? true : nil, focused: focus == key)
        }
        let list = Element(
            role: "AXList", identity: ElementIdentity("channels"), roleDescription: "list",
            children: channels.enumerated().map { element("channel-\($0.offset)", "AXRow", "row", title: $0.element) })
        let chat = Element(
            role: "AXList", identity: ElementIdentity("messages"), roleDescription: "list", title: "Messages",
            children: messages.enumerated().map {
                element("message-\($0.offset)", "AXStaticText", "text", value: $0.element)
            })
        let page = Element(
            role: "AXWebArea", identity: ElementIdentity("page"), roleDescription: "HTML content", url: address,
            children: [
                list, chat, element("box", "AXTextArea", "text entry area", value: draft),
                element("send", "AXButton", "button", title: "Send"),
            ])
        let root = Element(
            role: "AXWindow", identity: ElementIdentity("window"), roleDescription: "standard window", title: title,
            frame: frame, children: [page])
        return WindowRead(
            window: Window(pid: 4, number: 40, title: title, frame: frame), appName: "Chat", roots: [root],
            lineage: "one")
    }
}

struct ChangeCheckTests {
    @Test func aPartialWalkCannotEstablishAddedOrRemovedControls() {
        var ids = ElementIDs()
        let read = Chat().read
        let complete = Revision(read, previous: nil, ids: &ids)
        let partial = Revision(
            WindowRead(window: read.window, appName: read.appName, roots: [], lineage: read.lineage, complete: false),
            previous: complete, ids: &ids)
        let before = StateText.Baseline(complete)
        #expect(ChangeCheck.changes(partial, since: before).removed.isEmpty)
        #expect(ChangeCheck.changes(complete, since: StateText.Baseline(partial)).added.isEmpty)
        let stale = ChangeCheck.clash(.point, by: .person(typing: false), saw: before, now: partial, focused: nil)
        #expect(stale != nil)
    }

    /// What the agent saw, and the same window after `change`.
    private func pair(_ change: (inout Chat) -> Void) -> (saw: StateText.Baseline, now: Revision) {
        var ids = ElementIDs()
        var chat = Chat()
        let first = Revision(chat.read, previous: nil, ids: &ids)
        change(&chat)
        let second = Revision(chat.read, previous: first, ids: &ids)
        return (StateText.Baseline(first, focused: id("box", in: first)), second)
    }

    private func id(_ key: String, in revision: Revision) -> ElementID? {
        revision.lines.first { revision.element($0.id)?.element.identity == ElementIdentity(key) }?.id
    }

    /// An input, with elements named by their keys in `Chat`.
    private enum Input {
        case click(String)
        case write(String)
        case keyboard
        case point
        case menu
    }

    private func check(
        _ input: Input, by actor: ChangeActor, focus: String? = "box", _ change: (inout Chat) -> Void
    ) -> AppChange? {
        let (saw, now) = pair(change)
        let kind: InputKind =
            switch input {
            case .click(let key): .element(id(key, in: now) ?? ElementID(-1), writes: false)
            case .write(let key): .element(id(key, in: now) ?? ElementID(-1), writes: true)
            case .keyboard: .keyboard
            case .point: .point
            case .menu: .menu
            }
        return ChangeCheck.clash(kind, by: actor, saw: saw, now: now, focused: focus.flatMap { id($0, in: now) })
    }

    private let person = ChangeActor.person(typing: true)

    // MARK - content that changes by itself

    @Test func newMessagesNeverStopAnInput() {
        let arrive: (inout Chat) -> Void = { $0.messages += ["New one", "Another"] }
        #expect(check(.click("channel-1"), by: .app, arrive) == nil)
        #expect(check(.keyboard, by: .app, arrive) == nil)
        #expect(check(.point, by: .app, arrive) == nil)
        #expect(check(.menu, by: .app, arrive) == nil)
    }

    @Test func anElementThatChangedByItselfIsStillTheAgentsChoice() {
        #expect(check(.click("channel-1"), by: .app) { $0.channels[1] = "random (3)" } == nil)
    }

    @Test func aPageTitleCountingMessagesIsNotAnotherPage() {
        #expect(check(.click("send"), by: .app) { $0.title = "(3) general" } == nil)
    }

    // MARK - the person's changes

    @Test func thePersonsWorkElsewhereInTheWindowLetsTheInputRun() {
        let scrolled: (inout Chat) -> Void = { $0.messages = ["Lunch?", "Hi again"] }
        #expect(check(.click("send"), by: .person(typing: false), scrolled) == nil)
        #expect(check(.keyboard, by: .person(typing: false), scrolled) == nil)
    }

    @Test func thePersonsDraftIsNeverOverwritten() {
        let typed: (inout Chat) -> Void = { $0.draft = "Running late" }
        let (_, now) = pair(typed)
        let box = id("box", in: now) ?? ElementID(-1)
        #expect(check(.write("box"), by: person, typed) == .draft(box))
        #expect(check(.keyboard, by: person, typed) == .draft(box))
    }

    @Test func thePersonChangingTheNamedElementStopsTheInput() {
        let renamed: (inout Chat) -> Void = { $0.channels[1] = "random-old" }
        let (_, now) = pair(renamed)
        #expect(check(.click("channel-1"), by: person, renamed) == .element(id("channel-1", in: now) ?? ElementID(-1)))
    }

    @Test func keysWaitWhenThePersonMovedTheFocus() {
        #expect(
            check(.keyboard, by: person, focus: "send") { $0.focus = "send" } == .focusMoved(byPerson: true))
        #expect(check(.keyboard, by: person, focus: nil) { $0.focus = "" } == .focusMoved(byPerson: true))
    }

    /// A background app may report its focus in one read and not the next.
    @Test func aFocusThatOnlyBecameUnreadableByItselfIsNoClash() {
        #expect(check(.keyboard, by: .app, focus: nil) { $0.focus = "" } == nil)
        #expect(
            check(.keyboard, by: .app, focus: "send") { $0.focus = "send" } == .focusMoved(byPerson: false))
    }

    // MARK - another page, or a moved window

    @Test func anotherPageStopsEveryInputWhoeverOpenedIt() {
        let moved: (inout Chat) -> Void = { $0.address = "https://chat.example/random" }
        #expect(check(.click("send"), by: .app, moved) == .navigated(byPerson: false))
        #expect(check(.menu, by: person, moved) == .navigated(byPerson: true))
        #expect(check(.click("send"), by: person) { $0.title = "random" } == .navigated(byPerson: true))
    }

    @Test func aPointNeedsTheWindowWhereItWas() {
        #expect(
            check(.point, by: .app) { $0.frame = Rect(x: 40, y: 0, width: 900, height: 700) } == .windowMoved)
        #expect(check(.point, by: person) { $0.messages += ["New"] } == .pointStale)
        #expect(check(.point, by: person) { _ in } == nil)
    }

    // MARK - what the output says

    @Test func theChangesAreCountedAgainstWhatTheAgentSaw() {
        let (saw, now) = pair {
            $0.messages = ["Hi", "Lunch? Yes"]
            $0.channels.removeLast()
            $0.messages += ["New"]
        }
        let changes = ChangeCheck.changes(now, since: saw)
        #expect(changes.changed == [id("message-1", in: now)].compactMap { $0 })
        #expect(changes.added.count == 1)
        #expect(changes.removed.count == 1)
    }

    @Test func theOutputSaysWhoChangedTheAppBeforeTheCommand() {
        let changes = ChangeCheck.Changes(
            changed: (1...7).map(ElementID.init), added: [ElementID(9), ElementID(10)], removed: [ElementID(8)])
        #expect(
            ExternalChange(app: "Slack", actor: .app, changes: changes).text
                == "Slack changed after your last output, before your command ran: elements 1, 2, 3, 4, 5 and 2 more "
                + "changed, "
                + "2 elements appeared and 1 disappeared.")
        #expect(
            ExternalChange(
                app: "Slack", actor: .person(typing: true),
                changes: ChangeCheck.Changes(changed: [ElementID(31)], added: [], removed: [])
            ).text == "The user typed in Slack after your last output. Before your command ran, element 31 changed.")
        #expect(
            ExternalChange(app: "Slack", actor: .app, changes: ChangeCheck.Changes(changed: [], added: [], removed: []))
                .text == nil)
    }
}
