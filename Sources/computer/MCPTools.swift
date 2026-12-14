// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

enum MCPTools {
    static let list: [JSONValue] = [
        tool(
            "js",
            """
            Operate Mac apps and background Chrome tabs in a persistent JavaScript session.
            const app = cua.getApp(name) prints the current window. Use cua.listApps() to discover apps.
            app.windows() lists titles. app.window(title) selects one. For duplicate titles use app.windowHandles() and read each {id, title, app} through its own app.state(). Without a browser connection, use computer.app('Google Chrome',{emit:false}).windowHandles() and each handle.app.tabStrip() for native tabs only. These element IDs are not browser tab IDs.
            app.elements(), app.find(words) and app.waitFor(words) return arrays of elements with IDs.
            Batch known steps: app.click(id), app.action(id, "Open"), app.setValue(id, text), app.paste(text),
            app.pressKey("super+s"), app.menu("File > Save"), app.scroll(id, "down", 1), app.drag([x,y],[x,y]).
            Verify with app.getAXState({disableDiffing:true}) or app.getScreenshot(). After an uncertain
            action, inspect the result before doing anything else. Never blindly replay input.

            Browser steps run in order. Check computer.browsers() and choose the exact profile ID if needed.
            - computer.run({ url, close: true, steps: [
                { op: "upload", target: "file", files: ["/abs/path"] },
                { op: "fill", target: "placeholder or label", value: "text", enter: true },
                { op: "check", target: "item text" },
                { op: "click", target: "Button label" },
                { op: "waitFor", text: "Expected text" },
                { op: "read", what: "headings|list|links|text|affordances" }
              ]})
            - More steps: {op:"hover", target:"Actions"}, {op:"drag", from:[x,y], to:[x,y]},
              {op:"scroll", target:[x,y], direction:"right"}, {op:"select", target:"Carrier", value:"Express"}.
            - For a custom stroke, tab.run([{op:"drag", path:[[10,20],[40,60],[90,20]], modifiers:["Shift"], holdMs:0}]).
              Use 2–128 viewport points. Optional modifiers and initial hold (0–2000 ms) require path.
            - computer.parallel([{ url, steps: [{ op: "read", what: "headings" }] }, ...]) opens and runs
              multiple background tabs concurrently in one call.
            - Local JIT skills: computer.skill.save(name, spec), computer.skill.run(name, params), list().
            - For exports use computer.newTab(url, {preferDownloads:true}) before editing. The initial page
              sees no native Open or Save picker so sites with a download fallback can use it.
            - Tab handle: computer.newTab(url, {profile}), computer.tab(tabId). Methods: run(steps),
              fill(label, val, {enter}), check(label), uncheck(label), click(id|label|[x,y]),
              upload(id|label, path|paths), waitFor(text), read(what|css), ocr(query?), clickText(text),
              network(), fetch(url, opts), state/getAXState, find(words), eval(expr), back(), forward(), reload(), close().
              Upload verifies selection. For auto-uploads use tab.upload(target, path, "Receipt stored")
              or receipt:"Receipt stored" on an upload step. Use a specific success phrase. A fresh visible
              form status and a completed write or full Content-Range transfer are required. Returns page text.
              Verified chunks extend the default wait within the call deadline. An upload step can set timeoutMs (1–50000).
              For a specific status element use {css:"#receipt",prefix:"Receipt stored"} instead of the phrase.
              If selection is unconfirmed, inspect the form without repeating the upload or the batch.
              For one export click use const file = source.download("Export"), then destination.upload(target, file)
              in the same profile and session. For other gestures compare tab.network() before and after for a new
              completed DOWNLOAD guid, receivedBytes and file. Use entry.file as the path, never guess it.
              If uncertain, inspect tab.network() without repeating the export.
              Use tab.screenshot() for a canvas or tab.screenshot({region:[x,y,width,height]}) for a viewport crop.
              After actions only changed controls may print. Use tab.state({full:true}) for a fresh tree.
            - Optional System-1 (when Use Jev is enabled): computer.jev.status/choose/verify/locate.

            Prefer computer.run / computer.parallel for known browser steps to finish in 1 call (include
            close: true and computer.end() in the same call when done). Do not sleep. Reads emit by default;
            silence with {emit:false} or write text with nodeRepl.write(value).
            """,
            properties: [
                "code": .object([
                    "type": .string("string"), "maxLength": .number(Double(EvaluateRequest.maximumCodeCharacters)),
                ]),
                "pdf": .object([
                    "type": .string("string"),
                    "description": .string(
                        "Absolute local PDF path attached for this call. computer.pdf() reads the first 12 saved pages without opening Preview. Use {pages:[2],scan:true} for an image and on-device OCR of one page. Use computer.pdf({pages:[3,1],rotations:[90,0],export:true}) for selected pages. For an exact copy use computer.pdf({pages:'all',export:true,ifMatch:prior.sha256}) in code. ifMatch is optional and rejects a changed source."
                    ),
                ]),
                "pdfOutput": .object([
                    "type": .string("string"),
                    "description": .string(
                        "Only an absolute path string such as /tmp/Final.pdf. With pdf attached and export:true in code, saves one new file in an existing local folder. Omit for temporary copies. Never overwrites. On file_exists inspect the existing file. Reattach the returned path to verify sha256."
                    ),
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
