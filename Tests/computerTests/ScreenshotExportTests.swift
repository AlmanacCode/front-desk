// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import computer

struct ScreenshotExportTests {
    @Test func exportCopiesCapturesInOrderAndKeepsExistingFiles() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: "ScreenshotExportTests-\(UUID().uuidString)")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let first = folder.appending(path: "capture-first.jpg")
        let second = folder.appending(path: "capture-second.jpg")
        let destination = folder.appending(path: "export.jpg")
        let existing = folder.appending(path: "existing.jpg")
        try Data("first".utf8).write(to: first)
        try Data("second".utf8).write(to: second)
        try Data("keep me".utf8).write(to: existing)
        let a = ScreenshotFile(path: first.path, width: 1, height: 1)
        let b = ScreenshotFile(path: second.path, width: 1, height: 1)
        let lines = [
            BatchLine(text: "first", command: .screenshot(file: destination.path)),
            BatchLine(text: "second", command: .screenshot(file: existing.path)),
        ]
        let result = Run.export(
            RunReply(
                output: """
                    Saved image of "First" in Preview: \(a.path) (1×1 pixels).
                    Saved image of "Second" in Preview: \(b.path) (1×1 pixels).
                    """,
                ran: lines.map(\.text), screenshot: b, exports: [a, b]), for: lines)
        #expect(try String(contentsOf: destination, encoding: .utf8) == "first")
        #expect(try String(contentsOf: existing, encoding: .utf8) == "keep me")
        #expect(result.output.contains(destination.path))
        #expect(result.output.contains(second.path))
        #expect(result.screenshot == b)
        #expect(result.problem?.type == .invalidCommand)
    }

    @Test func coordinatesOutsideIntegerRangeCanBeRendered() {
        let point = ScreenshotPoint(x: 1e30, y: 3.5)
        #expect(point.description == "1e+30,3.5")
    }
}
