// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Darwin
import Foundation
import Testing
import Wire

@testable import Host

@Suite("BrowserDesk")
struct BrowserDeskTests {
    @Test("discovers profile, opens background tab, diffs elements, enforces protected domains and Stop")
    func endToEndBrowserProtocol() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "fd-browser-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let stops = StopSwitch(file: dir.appending(path: "stops.json"), now: .now)
        let desk = BrowserDesk(stops: stops, caches: dir)

        var pair: [Int32] = [-1, -1]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        let hostEnd = Descriptor(pair[0])
        let extEnd = Descriptor(pair[1])

        let serveTask = Task { await desk.serve(hostEnd) }

        // Fake extension task: sends hello and answers RPCs.
        let extTask = Task {
            let hello = JSONValue.object([
                "event": .string("hello"),
                "browser": .string("Chrome"),
                "profile": .string("Personal"),
                "fileAccessAllowed": .bool(true),
                "tabs": .array([
                    .object([
                        "tabId": .number(10),
                        "windowId": .number(1),
                        "title": .string("Budget - Google Sheets"),
                        "url": .string("https://docs.google.com/spreadsheets/d/abc123/edit"),
                        "active": .bool(false),
                        "pinned": .bool(false),
                        "attached": .bool(false),
                    ])
                ]),
            ])
            if let data = try? WireCoding.encodeLine(hello) {
                _ = extEnd.writeAll(data)
            }

            var lines = LineBuffer()
            var stateCallCount = 0
            for await chunk in extEnd.chunks(threadName: "fake ext") {
                guard let parsedLines = try? lines.append(chunk) else { break }
                for line in parsedLines {
                    guard let req = try? WireCoding.decode(JSONValue.self, from: line),
                        case .object(let obj) = req,
                        case .number(let id) = obj["id"],
                        case .string(let method) = obj["method"]
                    else { continue }
                    let result: JSONValue
                    switch method {
                    case "tabs.list":
                        result = .object([
                            "tabs": .array([
                                .object([
                                    "tabId": .number(10),
                                    "windowId": .number(1),
                                    "title": .string("Budget - Google Sheets"),
                                    "url": .string("https://docs.google.com/spreadsheets/d/abc123/edit"),
                                    "active": .bool(false),
                                    "pinned": .bool(false),
                                    "attached": .bool(true),
                                ])
                            ])
                        ])
                    case "tab.state":
                        stateCallCount += 1
                        let btnTitle = stateCallCount == 1 ? "File" : "File (open)"
                        result = .object([
                            "tabId": .number(10),
                            "title": .string("Budget - Google Sheets"),
                            "url": .string("https://docs.google.com/spreadsheets/d/abc123/edit"),
                            "selectedCell": .string("=SUM(B2:B10)"),
                            "elements": .array([
                                .object([
                                    "backendNodeId": .number(501),
                                    "role": .string("menuitem"),
                                    "title": .string(btnTitle),
                                    "value": .string(""),
                                    "description": .string(""),
                                    "editable": .bool(false),
                                    "states": .array([]),
                                    "depth": .number(0),
                                ])
                            ]),
                        ])
                    default:
                        result = .object(["ok": .bool(true)])
                    }
                    if let reply = try? WireCoding.encodeLine(JSONValue.object(["id": .number(id), "result": result])) {
                        _ = extEnd.writeAll(reply)
                    }
                }
            }
        }

        // Wait briefly for hello handshake.
        for _ in 0..<20 {
            if !(await desk.connectedProfiles()).isEmpty { break }
            try await Task.sleep(for: .milliseconds(25))
        }

        let session = SessionKey("test-session")
        let agent = Agent(name: "Codex", process: ProcessIdentity(pid: 4242, startMicroseconds: 1))

        // 1. Discover browser profiles
        let browsers = await desk.run(.listBrowsers, session: session, agent: agent)
        #expect(browsers.problem == nil)
        #expect(browsers.output.contains("Chrome — Personal"))

        // 2. Protected domain refused
        let blocked = await desk.run(
            .openTab(url: "https://my.1password.com/vaults", profile: nil, foreground: false),
            session: session, agent: agent)
        #expect(blocked.problem?.type == .appProtected)

        // 3. Select background Sheets tab -> prints state + selected cell
        let selected = await desk.run(.selectTab(tabID: 10, profile: nil), session: session, agent: agent)
        #expect(selected.problem == nil)
        #expect(selected.output.contains("Budget - Google Sheets"))
        #expect(selected.output.contains("Selected cell: =SUM(B2:B10)"))
        #expect(selected.output.contains("100000 menuitem \"File\""))

        // 4. Subsequent click -> returns compact diff (`~ 100000 menuitem "File (open)"`)
        let clicked = await desk.run(
            .click(tabID: nil, target: .element(id: ElementID(100_000)), options: Click()),
            session: session, agent: agent)
        #expect(clicked.problem == nil)
        #expect(clicked.output.contains("~ 100000 menuitem \"File (open)\""))

        // 5. Stop switch blocks subsequent actions
        _ = stops.stop(session, at: .now)
        let afterStop = await desk.run(
            .state(tabID: nil, full: false, screenshot: false), session: session, agent: agent)
        #expect(afterStop.problem?.type == .userStopped)

        extEnd.shutdown()
        extEnd.close()
        extTask.cancel()
        serveTask.cancel()
    }
}
