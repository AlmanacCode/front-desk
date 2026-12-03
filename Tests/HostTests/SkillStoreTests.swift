// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Host

@Suite("SkillStore")
struct SkillStoreTests {
    @Test("saves, lists, substitutes placeholders, and deletes skills")
    func roundTripSkillStore() throws {
        let dir = FileManager.default.temporaryDirectory.appending(
            path: "front-desk-skills-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer {
            do { try FileManager.default.removeItem(at: dir) } catch {}
        }

        let store = SkillStore(folder: dir)
        #expect(store.list().isEmpty)

        let skill = SavedSkill(
            name: "upload-report",
            profile: "chrome:Default",
            url: "https://example.com/{{tenant}}/upload",
            closeAfter: true,
            steps: [
                .object([
                    "op": .string("upload"),
                    "target": .string("file"),
                    "files": .array([.string("{{filePath}}")]),
                ]),
                .object(["op": .string("click"), "target": .string("Upload")]),
            ],
            updatedAt: "2026-12-04T00:00:00Z")

        _ = try store.save(skill).get()
        #expect(store.list().map(\.name) == ["upload-report"])
        let loaded = try #require(store.load(name: "upload-report"))
        #expect(loaded == skill)

        let params = ["tenant": "acme", "filePath": "/tmp/q4.pdf"]
        let resolvedURL = SkillStore.substituteString(loaded.url ?? String(), params: params)
        #expect(resolvedURL == "https://example.com/acme/upload")

        let resolvedSteps = loaded.steps.map { SkillStore.substitute($0, params: params) }
        if case .object(let firstStep) = resolvedSteps[0],
            case .array(let files) = firstStep["files"],
            case .string(let path) = files.first
        {
            #expect(path == "/tmp/q4.pdf")
        } else {
            Issue.record("Expected substituted file path inside step")
        }

        #expect(store.delete(name: "upload-report"))
        #expect(store.list().isEmpty)
    }

    @Test("rejects path traversal skill names")
    func rejectsUnsafeNames() {
        let dir = FileManager.default.temporaryDirectory.appending(
            path: "front-desk-skills-\(UUID().uuidString)", directoryHint: .isDirectory)
        let store = SkillStore(folder: dir)
        let bad = SavedSkill(
            name: "../escape", profile: nil, url: nil, closeAfter: false, steps: [], updatedAt: "2026-12-04T00:00:00Z")
        let result = store.save(bad)
        if case .success = result {
            Issue.record("Unsafe skill name should be rejected")
        }
    }
}
