// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Engine

struct MCPResultTests {
    @Test(arguments: ["textedit-new", "textedit-typed"])
    func recordedWindowReplyRetainsEveryField(_ fixture: String) throws {
        let directory = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Replies")
        let data = try Data(contentsOf: directory.appending(path: "get_window_state-\(fixture).json"))
        let expected = try WireCoding.decode(JSONValue.self, from: data)
        #expect(try WireCoding.decode(MCPResult.self, from: data).value == expected)
    }

    @Test(arguments: [
        #"{"structuredContent":{"elements":[{"element_key":"a","depth":2,"frame":{"x":-2,"width":3},"selected":false,"actions":["AXPress"],"value":1,"extension":{"flag":true}}],"observations":[{"role":"AXStaticText","title":"雪"}]}}"#,
        #"{"structuredContent":{"elements":[{"frame":null},{"title":3,"actions":false},{"enabled":"yes"},null,"unknown",[]],"observations":null},"_meta":{"times":[10]}}"#,
        #"{"isError":true,"content":[{"text":"closed"}],"structuredContent":{"elements":{},"status":"refused"}}"#,
        #"{"structuredContent":[null],"extra":true}"#, #"{"structuredContent":null}"#, #"["ok"]"#, #"42"#,
    ])
    func resultRetainsAllFieldsAndTypes(_ json: String) throws {
        let expected = try WireCoding.decode(JSONValue.self, from: Data(json.utf8))
        let data = Data(("{\"id\":8,\"result\":" + json + "}").utf8)
        let reply = try WireCoding.decode(MCPReply.self, from: data)
        #expect(reply.id == 8)
        #expect(reply.result?.value == expected)
    }
}
