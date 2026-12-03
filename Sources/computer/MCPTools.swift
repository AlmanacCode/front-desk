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

            FASTEST browser pattern (1 call, true background tabs, zero focus steal):
            - computer.run({ url, close: true, steps: [
                { op: "upload", target: "file", files: ["/abs/path"] },
                { op: "fill", target: "placeholder or label", value: "text", enter: true },
                { op: "check", target: "item text" },
                { op: "click", target: "Button label" },
                { op: "waitFor", text: "Expected text" },
                { op: "read", what: "headings|list|links|text|affordances" }
              ]})
            - computer.parallel([{ url, steps: [{ op: "read", what: "headings" }] }, ...]) opens and runs
              multiple background tabs concurrently in one call.
            - Local JIT skills: computer.skill.save(name, spec), computer.skill.run(name, params), list().
            - Tab handle: computer.newTab(url, {profile}), computer.tab(tabId). Methods: run(steps),
              fill(label, val, {enter}), check(label), uncheck(label), click(id|label|[x,y]),
              upload(id|label, path), waitFor(text), read(what|css), ocr(query?), clickText(text),
              network(), fetch(url, opts), state/getAXState, find(words), eval(expr), screenshot(), close().
            - Optional System-1 (when Use Jev is enabled): computer.jev.status/choose/verify/locate.

            Prefer computer.run / computer.parallel for known browser steps to finish in 1 call (include
            close: true and computer.end() in the same call when done). Do not sleep. Reads emit by default;
            silence with {emit:false} or write text with nodeRepl.write(value).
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
