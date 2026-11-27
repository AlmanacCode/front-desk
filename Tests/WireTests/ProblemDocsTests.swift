// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

/// Problem types are public API, so docs/problems.md lists each one, with the title, category and
/// exit status the code gives it. A new type without its row fails here.
struct ProblemDocsTests {
    static let page = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "docs/problems.md")

    @Test(arguments: ProblemType.allCases)
    func eachTypeHasItsRow(_ type: ProblemType) throws {
        // The one type whose category depends on what failed has its own test.
        guard type != .internalError else { return }
        let text = try String(contentsOf: Self.page, encoding: .utf8)
        let problem = Problem(type, detail: "")
        let row =
            "| <a id=\"\(type.rawValue)\"></a>`\(type.rawValue)` | \(type.title) | `\(problem.category.rawValue)` | \(problem.exitStatus) |"
        #expect(text.contains(row))
    }

    /// The one type whose category depends on what failed.
    @Test func internalErrorHasItsRow() throws {
        let text = try String(contentsOf: Self.page, encoding: .utf8)
        #expect(text.contains("| <a id=\"internal_error\"></a>`internal_error` | \(ProblemType.internalError.title) |"))
    }
}
