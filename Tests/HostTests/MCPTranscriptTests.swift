// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Testing
import Wire

@testable import Host
@testable import computer

struct MCPTranscriptTests {
    @Test func mcpRepliesThroughTheRealRunner() async throws {
        // A two-pixel-square JPEG. The golden tests bytes, media type and suppression together.
        let jpeg = try #require(
            Data(
                base64Encoded: """
                    /9j/4AAQSkZJRgABAgAAAQABAAD//gAQTGF2YzYyLjExLjEwMAD/2wBDAAgEBAQEBAUFBQUFBQYGBgYGBgYGBgYGBgYHBwcICAgHBwcGBgcHCAgICAkJCQgICAgJCQoKCgwMCwsODg4RERT/xABLAAEBAAAAAAAAAAAAAAAAAAAABwEBAAAAAAAAAAAAAAAAAAAAABABAAAAAAAAAAAAAAAAAAAAABEBAAAAAAAAAAAAAAAAAAAAAP/AABEIAAIAAgMBIgACEQADEQD/2gAMAwEAAhEDEQA/AL+AD//Z
                    """))
        let engine = FormEngine(jpeg: jpeg)
        let stops = StopSwitch(file: nil, now: .now)
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        let runners = ScriptRunners(executable: ScriptHarness.runner, stops: stops)
        let files = ScriptHarness.files()
        defer {
            do { try FileManager.default.removeItem(at: files.folder) } catch {
                Issue.record("Could not clean up the runner fixture: \(error)")
            }
        }
        var server = MCPServer(
            evaluate: { code, deadline, pdf, pdfOutput in
                let request = EvaluateRequest(
                    session: nil, shell: .other, deadline: deadline, code: code, pdf: pdf, pdfOutput: pdfOutput)
                let call = ScriptHarness.call(request, engine: engine, sessions: sessions, files: files)
                return .success(await runners.evaluate(code, call: call))
            },
            forget: { deadline in
                let request = EvaluateRequest(session: nil, shell: .other, deadline: deadline, code: "")
                let call = ScriptHarness.call(request, engine: engine, sessions: sessions, files: files)
                return await runners.forget(call: call)
            })

        let fixture = ScriptTranscriptTests.folder.deletingLastPathComponent().appending(path: "mcp/code-mode.jsonl")
        let golden = try String(contentsOf: fixture, encoding: .utf8)
        var actual = ""
        for line in golden.split(separator: "\n") {
            let message = try WireCoding.decode(JSONValue.self, from: Data(line.utf8))
            guard let request = message["request"] else { continue }
            actual += String(line) + "\n"
            let encoded = try WireCoding.encodeLine(request)
            if let reply = await server.receive(encoded) {
                let fields = try WireCoding.decode(JSONValue.self, from: WireCoding.encodeLine(reply))
                actual += String(
                    decoding: try WireCoding.encodeLine(JSONValue.object(["reply": fields])), as: UTF8.self)
            }
        }
        if ProcessInfo.processInfo.environment["RECORD_TRANSCRIPTS"] == "1" {
            try actual.write(to: fixture, atomically: true, encoding: .utf8)
        } else {
            #expect(actual == golden)
        }
        #expect(
            await engine.inputs == [
                .clickElement(ElementLocator("first"), Click()), .setValue(ElementLocator("first"), "Ana"),
                .typeAt(ElementLocator("note"), "hello"), .keyAt(ElementLocator("note"), KeyChord(key: .named(.tab))),
            ])
    }
}
