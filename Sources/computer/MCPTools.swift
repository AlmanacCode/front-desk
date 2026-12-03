// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

enum MCPTools {
    static let list: [JSONValue] = [
        tool(
            "js",
            """
            Operate Mac apps and background Chrome tabs in a persistent JavaScript session.
            Apps: cua.getApp(name) or cua.listApps(). Batch known actions, then read app.getAXState() and verify.
            Browser tabs (true background tabs across signed-in Chrome profiles, zero focus steal):
            computer.browsers(), computer.tabs(), computer.newTab(url, {profile}), computer.tab(tabId).
            Tab methods: state/getAXState, find(words), click(id|[x,y]), set/setValue(id, text),
            type/typeText(text), key/pressKey(keys), upload(id, path), goto(url), screenshot/getScreenshot(),
            eval(expr), close().

            Prefer IDs from the latest tree. Use screenshot() for pixels. Do not sleep. Reads emit by default;
            silence them with {emit:false} or write text with nodeRepl.write(value).
            """,
            properties: [
                "code": .object([
                    "type": .string("string"), "maxLength": .number(Double(EvaluateRequest.maximumCodeCharacters)),
                ]),
                "title": .object(["type": .string("string"), "description": .string("Short description of the step.")]),
                "timeout_ms": .object([
                    "type": .string("integer"), "minimum": .number(1),
                    "maximum": .number(Double(Timing.mcpMaximumMilliseconds)),
                    "default": .number(Double(Timing.mcpDefaultMilliseconds)),
                ]),
            ],
            required: ["code"]),
        tool("js_reset", "Clear this session’s JavaScript variables. Use when you need a fresh context."),
    ]

    private static func tool(
        _ name: String, _ description: String, properties: [String: JSONValue] = [:], required: [String] = []
    ) -> JSONValue {
        .object([
            "name": .string(name), "description": .string(description),
            "inputSchema": .object([
                "type": .string("object"), "properties": .object(properties),
                "required": .array(required.map(JSONValue.string)),
                "additionalProperties": .bool(false),
            ]),
        ])
    }
}
