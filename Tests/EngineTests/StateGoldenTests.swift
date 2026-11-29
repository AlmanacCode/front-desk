// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Testing
import Wire

@testable import Engine

/// Recorded engine replies of a real TextEdit window, rendered through the adapter and the state
/// text renderer, against the exact text agents read. The goldens are the contract: change them
/// only with the code that changes the text.
struct StateGoldenTests {
    static let replies = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Replies")
    static let goldens = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Goldens")
    private let window = Window(pid: 43445, number: 19668, title: "Untitled 2")

    private func read(_ name: String) throws -> WindowRead {
        let data = try Data(contentsOf: Self.replies.appending(path: "get_window_state-\(name).json"))
        let reply = try JSONDecoder().decode(JSONValue.self, from: data)
        return ElementRecords.read(try #require(reply["structuredContent"]), window: window)
    }

    private func golden(_ name: String) throws -> String {
        try String(contentsOf: Self.goldens.appending(path: "\(name).txt"), encoding: .utf8)
            .trimmingCharacters(in: .newlines)
    }

    @Test(arguments: ["truncated", "observations_truncated", "depth_truncated"])
    func clippedRowsMarkTheWindowReadIncomplete(_ key: String) {
        let structured: JSONValue = .object([key: .bool(true), "elements": .array([])])
        #expect(!ElementRecords.read(structured, window: window).complete)
    }

    @Test(arguments: [0, 1])
    func theDepthLimitKeepsLaterRootsAndMarksOnlyClippedReadsPartial(extra: Int) {
        let last = Limits.readDepth + extra
        var rows: [JSONValue] = (0...last).map { level in
            var row: [String: JSONValue] = [
                "element_key": .string("group-\(level)"), "role": .string("AXGroup"),
                "depth": .number(Double(level)), "title": .string("Group \(level)"),
            ]
            if level > 0 { row["parent_key"] = .string("group-\(level - 1)") }
            return .object(row)
        }
        rows.append(.object(["role": .string("AXButton"), "title": .string("Later button"), "depth": .number(0)]))
        let read = ElementRecords.read(.object(["elements": .array(rows)]), window: window)
        #expect(read.complete == (extra == 0))
        #expect(read.roots.last?.title == "Later button")
        var item = read.roots.first
        var levels = 0
        while let group = item {
            levels += 1
            item = group.children.first
        }
        #expect(levels == Limits.readDepth + 1)
    }

    @Test func aNewDocumentPrintsTheFullTree() throws {
        var ids = ElementIDs()
        let revision = Revision(try read("textedit-new"), previous: nil, ids: &ids)
        let text = ([StateText.header(revision)] + StateText.full(revision)).joined(separator: "\n")
        let focus = try #require(StateText.trailer(revision, focus: .none))
        let expected = try golden("textedit-new-full")
        #expect(text + "\n" + focus == expected)
    }

    @Test func typingPrintsOnlyWhatChanged() throws {
        var ids = ElementIDs()
        let first = Revision(try read("textedit-new"), previous: nil, ids: &ids)
        let second = Revision(try read("textedit-typed"), previous: first, ids: &ids)
        let diff = try #require(StateText.diff(second, since: StateText.Baseline(first), seen: first.ids))
        let focus = try #require(StateText.trailer(second, focus: .none))
        let expected = try golden("textedit-typed-diff")
        #expect(diff.text(for: second) + "\n" + focus == expected)
    }

    @Test func aSecondReadOfTheSameWindowKeepsEveryID() throws {
        var ids = ElementIDs()
        let first = Revision(try read("textedit-new"), previous: nil, ids: &ids)
        let again = Revision(try read("textedit-new"), previous: first, ids: &ids)
        #expect(again.lines == first.lines)
        #expect(StateText.diff(again, since: StateText.Baseline(first), seen: first.ids)?.isEmpty == true)
    }

    @Test func withoutScreenRecordingTheHeaderTakesTheWindowsOwnTitle() throws {
        let data = try Data(contentsOf: Self.replies.appending(path: "get_window_state-textedit-new.json"))
        var structured = try #require(try JSONDecoder().decode(JSONValue.self, from: data)["structuredContent"])
        // The engine leaves `window_title` out when the window server's title is empty.
        guard case .object(var fields) = structured else { throw CocoaError(.coderInvalidValue) }
        fields["window_title"] = nil
        structured = .object(fields)
        let untitled = Window(pid: window.pid, number: window.number, title: "")
        let read = ElementRecords.read(structured, window: untitled)
        #expect(read.window.title == "Untitled 2")
        var ids = ElementIDs()
        #expect(StateText.header(Revision(read, previous: nil, ids: &ids)) == "Window \"Untitled 2\" in TextEdit.")
    }

    @Test func repeatedControlsKeepOnlyTheChildrenFromTheirOwnOccurrence() {
        func row(_ key: String, _ parent: String?, _ depth: Int, _ title: String) -> JSONValue {
            var fields: [String: JSONValue] = [
                "role": .string("AXGroup"), "element_key": .string(key), "depth": .number(Double(depth)),
                "title": .string(title),
            ]
            if let parent { fields["parent_key"] = .string(parent) }
            return .object(fields)
        }
        let rows = [
            row("w", nil, 0, "Main"), row("g", "w", 1, "First group"), row("a", "g", 2, "First child"),
            row("g", "w", 1, "Second group"), row("b", "g", 2, "Second child"),
        ]
        let read = ElementRecords.read(.object(["elements": .array(rows)]), window: window)
        #expect(read.complete)
        #expect(read.roots.first?.children.map { $0.children.map(\.title) } == [["First child"], ["Second child"]])
    }

    @Test func theMenuBarIsLeftOutOfTheWindow() throws {
        let read = try read("textedit-new")
        #expect(read.roots.map(\.role) == ["AXWindow"])
        #expect(read.lineage == "d9dbf7bd896548dba61078e140e87e86")
    }
}
