// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Testing
import Wire

@testable import Core

/// A tiny window described by keys: `button("a")` is a button whose identity is "a".
private func button(_ key: String, _ title: String? = nil, children: [Element] = []) -> Element {
    Element(
        role: "AXButton", identity: ElementIdentity(key), locator: ElementLocator("t-\(key)"),
        roleDescription: "button",
        title: title ?? key, children: children)
}

private func group(_ key: String, _ children: [Element]) -> Element {
    Element(
        role: "AXList", identity: ElementIdentity(key), roleDescription: "list", title: key, children: children)
}

private let window = Window(pid: 1, number: 10, title: "Main")

private func read(_ roots: [Element], lineage: String = "one", in target: Window = window) -> WindowRead {
    WindowRead(window: target, appName: "Fixture", roots: roots, lineage: lineage)
}

/// Element IDs by title, for reading the assertions.
private func ids(_ revision: Revision) -> [String: Int] {
    Dictionary(
        revision.lines.map { line in (revision.element(line.id)?.element.title ?? "?", line.id.rawValue) },
        uniquingKeysWith: { first, _ in first })
}

struct RevisionTests {
    @Test func aFirstReadNumbersInTreeOrder() {
        var counter = ElementIDs()
        let revision = Revision(
            read([group("w", [button("a"), button("b", children: [button("c")])])]), previous: nil, ids: &counter)
        #expect(revision.lines.map(\.id.rawValue) == [0, 1, 2, 3])
        #expect(revision.lines.map(\.depth) == [0, 1, 1, 2])
        #expect(revision.lines.map(\.parent?.rawValue) == [nil, 0, 0, 2])
    }

    @Test func anInsertKeepsEveryOtherIDAndTheNewElementGetsTheNextNumber() {
        var counter = ElementIDs()
        let first = Revision(read([group("w", [button("a"), button("b")])]), previous: nil, ids: &counter)
        let second = Revision(
            read([group("w", [button("a"), button("new"), button("b")])]), previous: first, ids: &counter)
        #expect(ids(second) == ["w": 0, "a": 1, "new": 3, "b": 2])
    }

    @Test func aRemovedIDIsNeverGivenAgain() {
        var counter = ElementIDs()
        let first = Revision(read([group("w", [button("a"), button("b")])]), previous: nil, ids: &counter)
        let second = Revision(read([group("w", [button("a")])]), previous: first, ids: &counter)
        let third = Revision(read([group("w", [button("a"), button("c")])]), previous: second, ids: &counter)
        #expect(ids(third)["c"] == 3)
        #expect(!third.ids.contains(ElementID(2)))
    }

    @Test(arguments: [false, true], [false, true])
    func aRebuiltTargetKeepsItsIDOnlyWithAnUnambiguousCompleteRead(duplicate: Bool, partial: Bool) {
        var counter = ElementIDs()
        let frame = Rect(x: 3, y: 2, width: 11, height: 13)
        func row(_ key: String, at frame: Rect) -> Element {
            var node = button(key, "Open")
            node.frame = frame
            return node
        }
        let first = Revision(
            read([group("w", [row("before", at: frame), button("other")])]), previous: nil, ids: &counter)
        let other = duplicate ? row("copy", at: Rect(x: 30, y: 2, width: 11, height: 13)) : button("other")
        let rebuilt = WindowRead(
            window: window, appName: "Fixture", roots: [group("w", [row("after", at: frame), other])],
            lineage: "one", complete: !partial)
        let second = Revision(rebuilt, previous: first, ids: &counter)

        if duplicate || partial {
            #expect(second.element(ElementID(1)) == nil)
        } else {
            #expect(second.element(ElementID(1))?.element.locator == ElementLocator("t-after"))
        }
    }

    @Test func reorderedElementsOnTheLongestRunKeepTheirIDs() {
        var counter = ElementIDs()
        let first = Revision(
            read([group("w", [button("a"), button("b"), button("c"), button("d")])]), previous: nil, ids: &counter)
        // d moved to the front: a, b, c are still in order and keep their IDs; d counts as new.
        let second = Revision(
            read([group("w", [button("d"), button("a"), button("b"), button("c")])]), previous: first, ids: &counter)
        #expect(ids(second) == ["w": 0, "d": 5, "a": 1, "b": 2, "c": 3])
    }

    @Test func controlsThatExchangeParentsAreNewInBothLocations() {
        var counter = ElementIDs()
        var a = button("a", "Open")
        a.identifier = "open"
        var b = button("b", "Open")
        b.identifier = "open"
        let first = Revision(
            read([group("left", [a]), group("right", [b])]), previous: nil, ids: &counter)
        let second = Revision(
            read([group("left", [b]), group("right", [a])]), previous: first, ids: &counter)

        #expect(second.element(ElementID(1)) == nil)
        #expect(second.element(ElementID(3)) == nil)
        #expect(second.element(ElementID(4))?.element.locator == b.locator)
        #expect(second.element(ElementID(5))?.element.locator == a.locator)
    }

    @Test func anElementThatMovesToAnotherParentGetsANewID() {
        var counter = ElementIDs()
        let first = Revision(
            read([group("w", [group("left", [button("x")]), group("right", [])])]), previous: nil, ids: &counter)
        let second = Revision(
            read([group("w", [group("left", []), group("right", [button("x")])])]), previous: first, ids: &counter)
        #expect(ids(first)["x"] == 2)
        #expect(ids(second)["x"] == 4)
        #expect(ids(second)["right"] == 3)
    }

    @Test func childrenOfANewParentAreNewEvenWhenTheirIdentityExisted() {
        var counter = ElementIDs()
        let first = Revision(read([group("w", [group("p", [button("x")])])]), previous: nil, ids: &counter)
        let second = Revision(read([group("w", [group("q", [button("x")])])]), previous: first, ids: &counter)
        #expect(ids(second) == ["w": 0, "q": 3, "x": 4])
    }

    @Test func twoElementsWithOneIdentityGetTwoIDs() {
        var counter = ElementIDs()
        let first = Revision(
            read([group("w", [button("a", "one"), button("a", "two")])]), previous: nil, ids: &counter)
        #expect(first.lines.count == 3)
        #expect(Set(first.lines.map(\.id)).count == 3)
    }

    @Test func aNewEngineInstanceStartsAfreshWithNewIDs() {
        var counter = ElementIDs()
        let first = Revision(read([group("w", [button("a")])], lineage: "one"), previous: nil, ids: &counter)
        let second = Revision(read([group("w", [button("a")])], lineage: "two"), previous: first, ids: &counter)
        #expect(second.lines.map(\.id.rawValue) == [2, 3])
    }

    @Test func idsNeverRepeatAcrossWindows() {
        var counter = ElementIDs()
        let main = Revision(read([group("w", [button("a")])]), previous: nil, ids: &counter)
        let other = Revision(
            read([group("w", [button("a")])], in: Window(pid: 2, number: 20, title: "Other")), previous: nil,
            ids: &counter)
        #expect(Set(main.lines.map(\.id)).isDisjoint(with: other.lines.map(\.id)))
    }

    @Test func emptyContainersAreLeftOutAndSingleChildContainersGiveWay() {
        var counter = ElementIDs()
        let wrapper = Element(
            role: "AXGroup", identity: ElementIdentity("g"), roleDescription: "group", children: [button("a")])
        let empty = Element(role: "AXGroup", identity: ElementIdentity("e"), roleDescription: "group")
        let revision = Revision(read([group("w", [wrapper, empty])]), previous: nil, ids: &counter)
        #expect(revision.lines.map(\.text) == ["list w", "button a"])
    }

    @Test func theLongestRunKeepsTheFirstIncreasingRun() {
        let run = Revision.longestIncreasingRun([(0, 3), (1, 0), (2, 1), (3, 2)])
        #expect(run == [1, 2, 3])
    }
}

struct StateTextTests {
    private func revisions(_ before: [Element], _ after: [Element]) -> (Revision, Revision) {
        var counter = ElementIDs()
        let first = Revision(read(before), previous: nil, ids: &counter)
        return (first, Revision(read(after), previous: first, ids: &counter))
    }

    @Test func noChangeIsOneLine() throws {
        let (first, second) = revisions([group("w", [button("a")])], [group("w", [button("a")])])
        let diff = try #require(StateText.diff(second, since: StateText.Baseline(first), seen: first.ids))
        #expect(diff.text(for: second) == "No changes in window \"Main\".")
    }

    @Test func changedAddedAndRemovedElements() throws {
        let before = [group("w", [button("a"), button("b"), button("c"), button("d"), button("e")])]
        let after = [group("w", [button("a", "A!"), button("d"), button("e"), button("f", children: [button("g")])])]
        let (first, second) = revisions(before, after)
        let diff = try #require(StateText.diff(second, since: StateText.Baseline(first), seen: first.ids))
        #expect(
            diff.text(for: second) == """
                Updates in window "Main" (~ changed, + added).
                Removed IDs: 2-3
                ~\t1 button A!
                +\t6 button f
                +\t\t7 button g
                """)
    }

    @Test func removalsNameOnlyIDsTheAgentSaw() throws {
        let before = [group("w", [button("a"), button("b"), button("c"), button("d")])]
        let (first, second) = revisions(before, [group("w", [button("a"), button("d")])])
        let diff = try #require(StateText.diff(second, since: StateText.Baseline(first), seen: [ElementID(2)]))
        #expect(diff.removed == [ElementID(2)])
    }

    @Test func partialReadsNeverReportAnUnvisitedControlAsRemoved() throws {
        var ids = ElementIDs()
        let full = Revision(read([button("a"), button("b")]), previous: nil, ids: &ids)
        let slice = WindowRead(
            window: window, appName: "Fixture", roots: [button("a")], lineage: "one", complete: false)
        let partial = Revision(slice, previous: full, ids: &ids)
        let diff = try #require(StateText.diff(partial, since: .init(full), seen: full.ids))
        #expect(diff.removed.isEmpty)
        #expect(diff.text(for: partial).contains("Some controls may be missing"))
        #expect(StateText.header(partial).contains("Some controls may be missing"))
        #expect(StateText.diff(full, since: .init(partial), seen: full.ids) == nil)
    }

    @Test func successivePartialReadsShowNewlyObservedRowsWithoutClaimingTheyWereAdded() throws {
        func partial(_ children: [Element]) -> WindowRead {
            WindowRead(
                window: window, appName: "Fixture", roots: [group("w", children)], lineage: "one", complete: false)
        }
        var ids = ElementIDs()
        let first = Revision(partial([button("a")]), previous: nil, ids: &ids)
        let next = Revision(partial([button("a", "Changed"), button("b")]), previous: first, ids: &ids)
        let diff = try #require(StateText.diff(next, since: .init(first), seen: first.ids))
        #expect(diff.lines == ["~\t1 button Changed", "\t2 button b"])
    }

    @Test func aDiffAsLongAsTheTreeBecomesTheFullTree() {
        let (first, second) = revisions(
            [group("w", [button("a"), button("b")])], [group("w", [button("x"), button("y")])])
        #expect(StateText.diff(second, since: StateText.Baseline(first), seen: first.ids) == nil)
    }

    @Test func clickEvidenceIgnoresExportPathsAndSeesChangesBeyondThePreview() {
        var ids = ElementIDs()
        var field = button("input")
        field.value = String(repeating: "a", count: 1500) + "1"
        let old = Revision(read([field]), previous: nil, ids: &ids, cut: { _ in "preview in file" })
        let unavailable = Revision(read([field]), previous: old, ids: &ids, cut: { _ in "export unavailable" })
        #expect(old.hasSameContent(as: unavailable))
        field.value = String(repeating: "a", count: 1500) + "2"
        let edited = Revision(read([field]), previous: unavailable, ids: &ids, cut: { _ in "export unavailable" })
        #expect(!edited.hasSameContent(as: unavailable))
    }

    @Test func focusIsReportedAlongsideSelectedTextOrElements() throws {
        var counter = ElementIDs()
        let frame = Rect(x: 0, y: 0, width: 10, height: 10)
        var focused = button("a")
        focused.focused = true
        var row = button("b")
        row.frame = frame
        let revision = Revision(read([group("w", [focused, row])]), previous: nil, ids: &counter)
        #expect(StateText.trailer(revision, focus: .none) == "Focus: 1 button a")
        let rows = FocusReading(focused: nil, selectedText: nil, selected: [(role: "AXButton", frame: frame)])
        #expect(
            try #require(StateText.trailer(revision, focus: rows)).hasPrefix(
                "Focus: 1 button a\n\nSelected elements:\n2 button b\n\nUse the request"))
        let text = FocusReading(focused: nil, selectedText: "hello", selected: [(role: "AXButton", frame: frame)])
        #expect(
            try #require(StateText.trailer(revision, focus: text)).hasPrefix(
                "Focus: 1 button a\n\nText selection:\n```\nhello\n```\n\nUse the request")
        )
    }

    @Test func overlappingSelectedElementsAppearOnceInTreeOrder() {
        let upper = Rect(x: 0, y: 0, width: 10, height: 10)
        let lower = Rect(x: 0, y: 10, width: 10, height: 10)
        var first = button("first")
        first.frame = upper
        var duplicate = button("duplicate")
        duplicate.frame = upper
        var last = button("last")
        last.frame = lower
        var counter = ElementIDs()
        let revision = Revision(read([first, duplicate, last]), previous: nil, ids: &counter)
        let focus = FocusReading(
            focused: nil, selectedText: nil,
            selected: [("AXButton", lower), ("AXButton", upper), ("AXButton", upper), ("AXRow", lower)])
        #expect(
            StateText.trailer(revision, focus: focus)
                == "Selected elements:\n0 button first\n2 button last\n\n" + StateText.selectionNote)
    }

    @Test func nativeSelectionChangesRequireIdentifiedRows() {
        var ids = ElementIDs()
        let top = Rect(x: 0, y: 0, width: 10, height: 10)
        let bottom = Rect(x: 0, y: 10, width: 10, height: 10)
        var first = button("first")
        first.frame = top
        var second = button("second")
        second.frame = bottom
        let before = Revision(read([first, second]), previous: nil, ids: &ids)
        first.frame = bottom
        second.frame = top
        let after = Revision(read([first, second]), previous: before, ids: &ids)
        func selected(_ frames: [Rect]) -> FocusReading {
            FocusReading(focused: nil, selectedText: nil, selected: frames.map { ("AXButton", $0) })
        }
        func changed(_ old: [Rect], _ new: [Rect]) -> Bool {
            StateText.focusChanged(
                from: selected(old), in: before, to: selected(new), in: after, includingSelection: true)
        }
        #expect(changed([top], [top]))
        #expect(!changed([top], [bottom]))
        #expect(!changed([], [bottom]))
        #expect(!changed([top, bottom], [bottom, top]))
        #expect(!changed([top], [Rect(x: 50, y: 50, width: 1, height: 1)]))
    }

    @Test func findPrintsMatchesWithTheirParentsAndChildren() {
        var counter = ElementIDs()
        let tree = [
            group(
                "w",
                [group("invoices", [button("row1", "INV 1 Oct", children: [button("dl", "Download")])]), button("z")])
        ]
        let revision = Revision(read(tree), previous: nil, ids: &counter)
        let found = StateText.find("oct inv", in: revision, limit: 50)
        #expect(
            found.text == """
                Window "Main" in Fixture. Matches for "oct inv" with surrounding elements:
                0 list w
                \t1 list invoices
                \t\t2 button INV 1 Oct
                \t\t\t3 button Download
                1 of 5 elements match.
                """)
    }

    @Test func aScriptSearchKeepsTreeOrderAfterInsertion() {
        let before = [group("w", [button("a", "Open first"), button("b", "Open last")])]
        let nested = group("mid", [button("new", "Open nested")])
        let after = [group("w", [button("a", "Open first"), nested, button("b", "Open last")])]
        let (_, revision) = revisions(before, after)
        let matches = StateText.matching("Open", in: revision)
        let elements = Call.elements(matches, in: revision)
        #expect(elements.map(\.title) == ["Open first", "Open nested", "Open last"])
        #expect(elements.map(\.id) == matches.map { $0.id.rawValue })
        #expect(elements.map(\.parent) == matches.map { $0.parent?.rawValue })
        #expect(Call.elements([], in: revision).isEmpty)
    }

    @Test func countsReadLikeProse() {
        #expect(StateText.count(1_212) == "1,212")
        #expect(StateText.count(999) == "999")
        #expect(StateText.count(1_000_000) == "1,000,000")
    }

    @Test func removedIDsAreSummarisedAsRanges() {
        #expect(ElementID.ranges([12, 13, 14, 40, 77, 78].map(ElementID.init)) == "12-14, 40, 77-78")
    }
}

extension RevisionTests {
    @Test(arguments: [
        ("tea", "tea!", "tea", false), ("tea", "teatea", "tea", true),
        ("tea old", "tea tea", "tea", true), ("aaaa", "aaaaa", "aaa", true),
        ("☕️ tea", "☕️ tea!", "☕️", false), ("☕️ tea", "☕️ ☕️", "☕️", true),
    ])
    func uncertainTypingCannotBeConfirmedByTextThatWasAlreadyThere(
        old: String, new: String, typed: String, confirms: Bool
    ) throws {
        func field(_ value: String) -> Element {
            Element(role: "AXTextField", identity: ElementIdentity("field"), value: value, focused: true)
        }
        var counter = ElementIDs()
        let before = Revision(read([field(old)]), previous: nil, ids: &counter)
        let after = Revision(read([field(new)]), previous: before, ids: &counter)
        let recipient = try #require(TextRecipient(in: before, target: nil, focus: .none))
        #expect(recipient.confirms(typed, in: after, focus: .none) == confirms)
    }
}

extension RevisionTests {
    @Test func targetedTypingFollowsTheFieldAcrossFocusAndRejectsAmbiguousGeometry() throws {
        let frame = Rect(x: 0, y: 0, width: 100, height: 40)
        func fields(_ first: String, _ second: String) -> [Element] {
            [("first", first), ("second", second)].map { name, value in
                Element(role: "AXTextField", identity: ElementIdentity(name), value: value, frame: frame)
            }
        }
        var counter = ElementIDs()
        let before = Revision(read(fields("Milk", "")), previous: nil, ids: &counter)
        let focus = FocusReading(focused: ("AXTextField", frame), selectedText: nil, selected: [], value: "Milk")
        #expect(TextRecipient(in: before, target: nil, focus: focus) == nil)
        let recipient = try #require(TextRecipient(in: before, target: before.lines[1].id, focus: focus))
        let wrong = Revision(read(fields("Milktea", "")), previous: before, ids: &counter)
        let right = Revision(read(fields("Milk", "tea")), previous: before, ids: &counter)
        #expect(!recipient.confirms("tea", in: wrong, focus: focus))
        #expect(recipient.confirms("tea", in: right, focus: focus))
    }
}

extension RevisionTests {
    @Test(arguments: [
        "confirmed", "new field", "different reading", "unreadable", "unchanged", "empty field", "missing value",
    ])
    func aPartialTreeCanCorroborateAValueChangeInOneFocusedField(_ scenario: String) {
        let frame = Rect(x: 10, y: 20, width: 120, height: 24)
        func revision(_ value: String?, key: String, previous: Revision?, ids: inout ElementIDs) -> Revision {
            let field = Element(
                role: "AXTextField", identity: ElementIdentity(key), value: value, focused: true, frame: frame)
            let slice = WindowRead(window: window, appName: "Fixture", roots: [field], lineage: "one", complete: false)
            return Revision(slice, previous: previous, ids: &ids)
        }
        func reading(_ value: String?) -> FocusReading {
            FocusReading(focused: ("AXTextField", frame), selectedText: nil, selected: [], value: value)
        }
        var ids = ElementIDs()
        let omitsValue = scenario == "empty field" || scenario == "missing value"
        let before = revision(omitsValue ? nil : "old", key: "field", previous: nil, ids: &ids)
        let value = scenario == "unchanged" ? "old" : "new"
        let after = revision(value, key: scenario == "new field" ? "replacement" : "field", previous: before, ids: &ids)
        let observed = scenario == "different reading" ? "another value" : value
        let confirmed = StateText.focusedValueChanged(
            from: reading(scenario == "unreadable" ? nil : (scenario == "empty field" ? "" : "old")),
            in: before, to: reading(observed), in: after)
        #expect(confirmed == (scenario == "confirmed" || scenario == "empty field"))
    }
}
