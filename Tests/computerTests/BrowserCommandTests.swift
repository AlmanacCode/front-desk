// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Testing
import Wire

@testable import computer

@Suite("BrowserCommand")
struct BrowserCommandTests {
    @Test("parses browsers, tabs, and background tab open")
    func parsesDiscoveryAndOpen() throws {
        #expect(try Invocation.parse(["browsers"]).get().command == .browser(.listBrowsers))
        #expect(
            try Invocation.parse(["tabs", "--profile", "Work"]).get().command == .browser(.listTabs(profile: "Work")))
        #expect(
            try Invocation.parse(["tab", "new", "https://sheets.new", "--profile", "Personal"]).get().command
                == .browser(.openTab(url: "https://sheets.new", profile: "Personal", foreground: false)))
        #expect(
            try Invocation.parse(["tab", "new", "https://sheets.new", "--foreground"]).get().command
                == .browser(.openTab(url: "https://sheets.new", profile: nil, foreground: true)))
    }

    @Test("parses explicit tab ID and session-default tab actions")
    func parsesTabActions() throws {
        #expect(try Invocation.parse(["tab", "42"]).get().command == .browser(.selectTab(tabID: 42, profile: nil)))
        #expect(
            try Invocation.parse(["tab", "click", "100004", "--double", "--with", "super"]).get().command
                == .browser(
                    .click(
                        tabID: nil, target: .element(id: ElementID(100_004)),
                        options: Click(button: .left, count: 2, modifiers: [.command]))))
        #expect(
            try Invocation.parse(["tab", "42", "upload", "100009", "/tmp/report.xlsx"]).get().command
                == .browser(.upload(tabID: 42, target: .element(id: ElementID(100_009)), files: ["/tmp/report.xlsx"])))
        #expect(
            try Invocation.parse(["tab", "state", "--full", "--screenshot"]).get().command
                == .browser(.state(tabID: nil, full: true, screenshot: true)))
        #expect(
            try Invocation.parse(["tab", "webmcp", "search", "{\"q\":\"ok\"}"]).get().command
                == .browser(.webmcpCall(tabID: nil, tool: "search", inputJSON: "{\"q\":\"ok\"}")))
    }

    @Test("parses multi-line browser heredoc batches including end")
    func parsesBrowserBatch() throws {
        let batch = """
            # Upload and submit in one batch
            tab 42 upload 100009 /tmp/report.txt
            tab 42 set 100010 "Draft Q4 plan"
            tab 42 click 100011
            tab 42 close
            end
            """
        let parsed = try Invocation.parse([], batch: batch).get()
        #expect(
            parsed.command
                == .browserBatch([
                    .browser(.upload(tabID: 42, target: .element(id: ElementID(100_009)), files: ["/tmp/report.txt"])),
                    .browser(.set(tabID: 42, id: ElementID(100_010), text: "Draft Q4 plan")),
                    .browser(
                        .click(
                            tabID: 42, target: .element(id: ElementID(100_011)),
                            options: Click(button: .left, count: 1, modifiers: []))),
                    .browser(.close(tabID: 42)),
                    .end,
                ]))
    }
}
