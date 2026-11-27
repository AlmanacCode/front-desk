// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

struct MCPStdioTests {
    @Test func theBinarySpeaksMCPWithoutOpeningTheHost() throws {
        let executable = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: ".build/debug/computer")
        let process = Process()
        process.executableURL = executable
        process.arguments = ["mcp"]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        defer { if process.isRunning { process.terminate() } }

        let requests = """
            {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}
            {"jsonrpc":"2.0","method":"notifications/initialized"}
            {"jsonrpc":"2.0","id":2,"method":"tools/list"}

            """
        try input.fileHandleForWriting.write(contentsOf: Data(requests.utf8))
        try input.fileHandleForWriting.close()
        let replies = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        var lines = LineBuffer()
        let messages = try lines.append(replies).map { try WireCoding.decode(JSONValue.self, from: $0) }
        #expect(messages.map { $0["id"] } == [.number(1), .number(2)])
        #expect(messages.first?["result"]?["protocolVersion"] == .string("2025-11-25"))
        #expect(
            messages.last?["result"]?["tools"]?.arrayValue?.compactMap { $0["name"]?.stringValue } == [
                "js", "js_reset",
            ])
    }
}
