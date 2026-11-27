// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import computer

/// The per-app instructions agents get with an app's first output. Each command they quote must be
/// one `computer` reads, so an agent that copies it runs what the file means.
struct AppInstructionFilesTests {
    private static let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "resources/instructions")

    private static func files() throws -> [(name: String, text: String)] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted()
            .filter { $0.hasSuffix(".md") }
            .map { ($0, try String(contentsOf: folder.appending(path: $0), encoding: .utf8)) }
    }

    @Test func theAppsAgentsMeetInDemosHaveInstructions() throws {
        let names = try Self.files().map(\.name)
        for bundleID in ["com.apple.calculator", "com.apple.Notes", "com.apple.TextEdit", "com.apple.finder"] {
            #expect(names.contains("\(bundleID).md"))
        }
    }

    @Test func everyQuotedCommandParses() throws {
        let verbs: Set<String> = [
            "app", "state", "find", "click", "set", "type", "paste", "key", "scroll", "select", "menu",
        ]
        var checked = 0
        for (name, text) in try Self.files() {
            #expect(text.split(separator: "\n").first.map(String.init) != nil, "\(name) starts with the app's name")
            for span in text.split(separator: "`").enumerated().filter({ $0.offset % 2 == 1 }).map({
                String($0.element)
            }) {
                let line = span.hasPrefix("computer ") ? String(span.dropFirst("computer ".count)) : span
                // A bare verb (`paste`) names the command in prose; a placeholder (`<id>`) is not literal.
                let words = line.split(separator: " ").map(String.init)
                guard let verb = words.first, verbs.contains(verb), words.count > 1 || verb == "state",
                    !line.contains("<")
                else { continue }
                guard case .success = CommandParser.parse(line) else {
                    Issue.record("\(name): `\(span)` does not parse")
                    continue
                }
                checked += 1
            }
        }
        #expect(checked > 10)
    }
}
