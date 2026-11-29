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
    @Test func nestedPagesKeepTheirAddressOrderAndAnUnaddressedPageIsStillWebContent() {
        var counter = ElementIDs()
        let child = Element(role: "AXWebArea", url: "https://frame.example")
        let page = Element(role: "AXWebArea", url: "https://page.example", children: [child])
        let first = Revision(read([page, child]), previous: nil, ids: &counter)
        #expect(first.addresses == ["https://page.example", "https://frame.example", "https://frame.example"])
        let loading = Revision(read([Element(role: "AXWebArea")]), previous: first, ids: &counter)
        #expect(loading.hasWebArea && loading.addresses.isEmpty)
        let native = Revision(read([button("done")]), previous: loading, ids: &counter)
        #expect(!native.hasWebArea && native.addresses.isEmpty)
    }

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

    @Test func lookupsReadTheRequestedRevisionAfterAnInsertion() {
        var counter = ElementIDs(startingAt: 1_000_000)
        let first = Revision(read([group("w", [button("a"), button("b")])]), previous: nil, ids: &counter)
        let second = Revision(
            read([group("w", [button("new"), button("a", "Updated"), button("b")])]), previous: first, ids: &counter)
        let retained = ElementID(1_000_001)
        #expect(first.element(retained)?.element.title == "a")
        #expect(second.element(retained)?.element.title == "Updated")
        #expect(first.element(ElementID(1_000_003)) == nil)
        #expect(second.element(ElementID(1_000_003))?.element.title == "new")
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

    @Test func compactTextKeepsLinksAndMakesLongListsExplorable() {
        let text = { (value: String) in Element(role: "AXStaticText", roleDescription: "text", value: value) }
        let href = Element(
            role: "AXLink", locator: ElementLocator("help"), roleDescription: "link", title: "Help",
            url: "https://example.com/help", children: [text("Help")])
        let items = (1...101).map { button("Part \($0)") }
        let (full, _) = revisions(
            [group("window", [text("Quick"), text("start"), href, group("parts", items)])], [])
        let compact = WindowText(full)

        #expect(ChangeCheck.changes(full, since: StateText.Baseline(full, view: compact)).isEmpty)
        #expect(compact.lines.contains { $0.text == "text Value: Quick start" })
        #expect(compact.lines.filter { $0.text.contains("Help") }.map(\.text) == ["link Help, URL: example.com/help"])
        let listID = full.lines.first { $0.text == "list parts" }?.id
        #expect(listID.flatMap { compact.more[$0] } == 1)
        #expect(!compact.lines.contains { $0.text == "button Part 101" })
        #expect(StateText.find("Part 101", in: full, limit: 10).text.contains("button Part 101"))

        let (_, shorter) = revisions(
            [group("window", [text("Quick"), text("start"), href, group("parts", items)])],
            [group("window", [text("Quick"), text("start"), href, group("parts", Array(items.dropLast()))])])
        #expect(WindowText(shorter).overflowText(since: compact.more).count == 1)
    }

    @Test func joinedValuesHaveRoomForLaterLines() {
        let value = String(repeating: "word ", count: 200)
        let paragraphs = (0..<25).map { _ in Element(role: "AXStaticText", roleDescription: "text", value: value) }
        let (revision, _) = revisions([group("window", paragraphs + [button("Continue")])], [])
        let compact = WindowText(revision).lines
        #expect(compact.dropFirst().dropLast().allSatisfy { $0.text.count < Limits.outputCharacters })
        #expect(compact.last?.text == "button Continue")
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

    @Test func aDiffAsLongAsTheTreeBecomesTheFullTree() {
        let (first, second) = revisions(
            [group("w", [button("a"), button("b")])], [group("w", [button("x"), button("y")])])
        #expect(StateText.diff(second, since: StateText.Baseline(first), seen: first.ids) == nil)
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

    @Test func duplicateSelectionsChooseTheFirstMatchingControlInTreeOrder() throws {
        let firstFrame = Rect(x: 0, y: 0, width: 10, height: 10)
        let lastFrame = Rect(x: 0, y: 20, width: 10, height: 10)
        var first = button("first")
        var duplicate = button("duplicate")
        var last = button("last")
        first.frame = firstFrame
        duplicate.frame = firstFrame
        last.frame = lastFrame
        var ids = ElementIDs()
        let revision = Revision(read([group("list", [first, duplicate]), last]), previous: nil, ids: &ids)
        let focus = FocusReading(
            focused: nil, selectedText: nil,
            selected: [
                ("AXButton", lastFrame), ("AXButton", firstFrame), ("AXButton", firstFrame), ("AXRow", lastFrame),
            ])
        #expect(
            StateText.trailer(revision, focus: focus)
                == "Selected elements:\n1 button first\n3 button last\n\n" + StateText.selectionNote)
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

    @Test func aListPreviewKeepsPromotedIDsAndDoesNotReportHiddenRowsAsRemoved() throws {
        var counter = ElementIDs()
        let first = button("first", "First")
        let late = button("late", "Row 317")
        let hidden = button("hidden", "Hidden")
        let expanded = Revision(read([group("list", [first, hidden, late])]), previous: nil, ids: &counter)
        let lateID = try #require(expanded.lines.last?.id)
        var list = group("list", [late, first])
        list.omittedChildren = 300
        let preview = Revision(read([list]), previous: expanded, ids: &counter)
        let view = WindowText(preview)

        #expect(preview.lines[1].id == lateID)
        #expect(view.overflowText(since: nil) == ["300 more children under 0. Use `computer find <words>` or scroll."])
        let diff = try #require(StateText.diff(preview, since: StateText.Baseline(expanded), seen: expanded.ids))
        #expect(diff.removed.isEmpty)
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
