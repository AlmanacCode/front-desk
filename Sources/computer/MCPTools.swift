// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

enum MCPTools {
    static let list: [JSONValue] = [
        tool(
            "js",
            """
            Operate Mac apps in a persistent JavaScript session. Start with cua.getApp(name) or cua.listApps().
            Batch known actions, then read app.getAXState() and verify the result. Prefer IDs from the latest tree.
            Use app.getScreenshot() for pixels. Do not sleep. Reads emit by default. Silence them with {emit:false}
            or write your own text with nodeRepl.write(value).

            Actions: click(id or [x,y], options?), typeText(text), pressKey(key), setValue(id, text),
            selectText(id, text, options?), scroll(id or [x,y], direction, pages?), performSecondaryAction(id, action).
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
