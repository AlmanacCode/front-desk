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
    @Test func fileUploadsPreserveOrderAndRejectTheWholeInvalidSelection() throws {
        let path = URL(filePath: #filePath)
        let sibling = path.deletingLastPathComponent().appending(path: "PDFAttachmentTests.swift")
        let first = JSONValue.string(path.path)
        let second = JSONValue.string(sibling.path)
        for field in ["file", "files"] {
            var step = [field: first]
            try BrowserUpload.normalize(&step)
            #expect(step == ["files": .array([first])])
        }
        var ordered: [String: JSONValue] = ["files": .array([second, first])]
        try BrowserUpload.normalize(&ordered)
        #expect(ordered["files"] == .array([second, first]))
        let receipt: JSONValue = .object(["css": .string("#result"), "prefix": .string("Stored")])
        for expectation in [receipt, .string("Stored")] {
            var step: [String: JSONValue] = ["file": first, "receipt": expectation]
            try BrowserUpload.normalize(&step)
            #expect(step == ["files": .array([first]), "receipt": expectation])
        }
        let invalidReceipts: [[String: JSONValue]] = [
            ["file": first, "receipt": .string(" ")],
            ["file": first, "receipt": .null],
            ["file": first, "receipt": .object(["css": .string("output")])],
            ["file": first, "receipt": .object(["prefix": .string("OK"), "css": .string("")])],
            ["file": first, "receipt": receipt, "timeoutMs": .number(-1)],
            ["file": first, "receipt": receipt, "timeoutMs": .number(50001)],
        ]
        for var step in invalidReceipts {
            do {
                try BrowserUpload.normalize(&step)
                Issue.record("Invalid receipt was accepted")
            } catch {
                #expect(error.type == .invalidCommand)
                #expect(error.effect == .none)
                #expect(error != BrowserUpload.invalid)
            }
        }
        let bad: [[String: JSONValue]] = [
            [:], ["files": .array([])], ["files": .array([first, .null])],
            ["files": .string("relative.pdf")], ["file": first, "files": second],
            ["file": .string(path.deletingLastPathComponent().path)],
        ]
        for var step in bad {
            #expect(throws: BrowserUpload.invalid) { try BrowserUpload.normalize(&step) }
        }
    }

    @Test func downloadReferencesAreBoundToOneFileRevision() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let file = dir.appending(path: "Diagram #7.svg")
        try Data("red".utf8).write(to: file)
        let guid = UUID().uuidString
        let ended = Date().timeIntervalSince1970 * 1000
        let ref = try #require(BrowserDownload(guid: guid, path: file.path, bytes: 3, ended: ended))
        #expect(BrowserDownload(guid: guid, path: file.path, bytes: 4, ended: ended) == nil)
        #expect(BrowserDownload(guid: guid, path: file.path, bytes: 3, ended: 0) == nil)
        #expect(throws: Problem.self) { try BrowserUpload.resolve([ref.file], downloads: []) }
        let selection = [#filePath, ref.file]
        #expect(try BrowserUpload.resolve(selection, downloads: [ref]) == [#filePath, file.path])
        try Data("tan".utf8).write(to: file, options: .atomic)
        #expect(throws: Problem.self) { try BrowserUpload.resolve(selection, downloads: [ref]) }
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: URL(filePath: #filePath))
        let size = try Data(contentsOf: file).count
        #expect(BrowserDownload(guid: guid, path: file.path, bytes: Double(size), ended: ended + 1000) == nil)
        try FileManager.default.removeItem(at: dir)
    }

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
                    case "tabs.close", "tab.tx":
                        let blocked = JSONValue.object([
                            "id": .number(id), "errorName": .string("UnsavedChangesError"),
                            "error": .string("Leave this tab open."),
                        ])
                        do {
                            _ = extEnd.writeAll(try WireCoding.encodeLine(blocked))
                        } catch {
                            Issue.record("Could not send the departure refusal")
                        }
                        continue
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

        #expect(browsers.output.contains("uploads:update-extension"))
        #expect(await desk.connectedProfiles().first?.uploads == .update)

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

        // 4. Find returns both human-readable text and structured elements for `computer js`
        let found = await desk.run(.find(tabID: nil, words: "File"), session: session, agent: agent)
        #expect(found.problem == nil)
        #expect(found.output.contains("100000 menuitem \"File\""))
        if case .array(let items) = found.data, case .object(let first) = items.first {
            #expect(first["id"] == .number(100_000))
            #expect(first["role"] == .string("menuitem"))
            #expect(first["title"] == .string("File"))
            #expect(first["line"] == .string("100000 menuitem \"File\""))
        } else {
            Issue.record("Expected structured elements array in BrowserReply.data for find")
        }
        let missing = await desk.run(.find(tabID: nil, words: "Nonexistent"), session: session, agent: agent)
        #expect(missing.data == .array([]))

        // 5. Subsequent click -> returns compact diff (`~ 100000 menuitem "File (open)"`)
        let clicked = await desk.run(
            .click(tabID: nil, target: .element(id: ElementID(100_000)), options: Click()),
            session: session, agent: agent)
        #expect(clicked.problem == nil)
        #expect(clicked.output.contains("~ 100000 menuitem \"File (open)\""))

        // A stale account selector must never send a batch to the previously selected tab.
        for id: Int? in [nil, 10] {
            let wrongAccount = await desk.run(
                .transaction(
                    tabID: id, profile: "Work", url: nil, foreground: false, closeAfter: true,
                    stepsJSON: #"[{"op":"read","what":"title"}]"#),
                session: session, agent: agent)
            #expect(wrongAccount.problem?.type == .appNotFound)
            #expect(wrongAccount.problem?.effect == Problem.Effect.none)
        }

        // Older profiles still support ordinary edits, but cannot attest to the
        // selection. Reject the whole batch before a preceding edit can run.
        let file = try String(decoding: JSONEncoder().encode(#filePath), as: UTF8.self)
        let steps = #"[{"op":"fill","target":"Name","value":"Draft"},{"action":"upload","file":\#(file)}]"#
        let uploads: [BrowserAction] = [
            .upload(tabID: nil, target: .element(id: ElementID(100_000)), files: [#filePath]),
            .transaction(tabID: nil, profile: nil, url: nil, foreground: false, closeAfter: false, stepsJSON: steps),
            .parallel(profile: nil, tasksJSON: #"[{"tabId":10,"steps":\#(steps)}]"#),
        ]
        for upload in uploads {
            let reply = await desk.run(upload, session: session, agent: agent)
            #expect(reply.problem?.type == .versionMismatch)
            #expect(reply.problem?.effect == Problem.Effect.none)
        }

        for tasks in [
            #"[{"tabId":10},{"profile":"Work","url":"https://example.com"}]"#,
            #"[{"tabId":10},{"tabId":10}]"#,
            #"[{"tabId":10},{"tabId":"10"}]"#,
            #"[{"tabId":10},{"steps":{"op":"upload"}}]"#,
            #"[{"tabId":10},{"steps":[{"op":["upload"]}]}]"#,
        ] {
            let reply = await desk.run(.parallel(profile: nil, tasksJSON: tasks), session: session, agent: agent)
            #expect(reply.problem?.type == .invalidCommand)
            #expect(reply.problem?.effect == Problem.Effect.none)
        }

        let mixed = await desk.parallelReply(
            .object([
                "ok": .bool(false),
                "results": .array([
                    .object(["tabId": .number(10), "ok": .bool(true)]),
                    .object(["tabId": .number(11), "ok": .bool(false), "errorName": .string("UploadUnconfirmedError")]),
                    .object([
                        "tabId": .number(12), "ok": .bool(false), "errorName": .string("UploadReceiptUnconfirmedError"),
                    ]),
                ]),
            ]))
        #expect(mixed.problem?.effect == .partial)
        #expect(mixed.problem?.detail.contains("Completed 1 of 3") == true)
        #expect(mixed.problem?.detail.contains("Tab 11 has an unconfirmed file selection") == true)
        #expect(mixed.problem?.detail.contains("Tab 12 has no verified new upload receipt") == true)

        let close = await desk.run(.close(tabID: nil), session: session, agent: agent)
        #expect(close.problem?.type == .appChanged)
        #expect(close.problem?.effect == Problem.Effect.none)
        let batch = await desk.run(
            .transaction(
                tabID: nil, profile: nil, url: nil, foreground: false, closeAfter: true,
                stepsJSON: #"[{"op":"fill","target":"Name","value":"Draft"}]"#),
            session: session, agent: agent)
        #expect(batch.problem?.type == .appChanged)
        #expect(batch.problem?.effect == .unknown)

        // 6. Stop switch blocks subsequent actions
        _ = stops.stop(session, at: .now)
        let afterStop = await desk.run(
            .state(tabID: nil, full: false, screenshot: false), session: session, agent: agent)
        #expect(afterStop.problem?.type == .userStopped)

        extEnd.shutdown()
        extEnd.close()
        extTask.cancel()
        serveTask.cancel()
    }

    @Test("expires hung browser RPC cleanly at deadline and fails pending RPCs on disconnect")
    func deadlineAndDisconnectCleanup() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "fd-browser-timeout-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let stops = StopSwitch(file: dir.appending(path: "stops.json"), now: .now)
        let desk = BrowserDesk(stops: stops, caches: dir)

        var pair: [Int32] = [-1, -1]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        let hostEnd = Descriptor(pair[0])
        let extEnd = Descriptor(pair[1])

        let serveTask = Task { await desk.serve(hostEnd) }
        let hello = JSONValue.object([
            "event": .string("hello"),
            "browser": .string("Chrome"),
            "profile": .string("Silent"),
            "fileAccessAllowed": .bool(true),
            "tabs": .array([]),
        ])
        let helloData = try WireCoding.encodeLine(hello)
        #expect(extEnd.writeAll(helloData))
        for _ in 0..<20 {
            if !(await desk.connectedProfiles()).isEmpty { break }
            try await Task.sleep(for: .milliseconds(25))
        }

        let session = SessionKey("timeout-session")
        let agent = Agent(name: "Antigravity", process: ProcessIdentity(pid: 5151, startMicroseconds: 1))

        // A connected profile can be identified without reading its pages.
        let resolved = await desk.run(.resolveBrowser(profile: "Silent"), session: session, agent: agent)
        #expect(resolved.output.hasPrefix("chrome:"))
        let stale = await desk.run(.listTabs(profile: "Sil"), session: session, agent: agent)
        #expect(stale.problem?.type == .appNotFound)
        let listing = await desk.run(
            .listTabs(profile: "Silent"), session: session, agent: agent,
            deadline: Deadline(fromNow: .milliseconds(120)))
        #expect(listing.problem?.type == .deadlineReached)
        #expect(listing.problem?.effect == Problem.Effect.none)
        #expect(!listing.output.contains("No open tabs"))
        let profiles = await desk.run(
            .listBrowsers, session: session, agent: agent, deadline: Deadline(fromNow: .milliseconds(120)))
        #expect(profiles.output.contains("Silent") && profiles.output.contains("tabs unavailable"))

        // 1. Silent extension -> returns deadline_reached (never hangs or claims computer_not_running)
        let timedOut = await desk.run(
            .parallel(profile: nil, tasksJSON: #"[{"url":"https://example.com"}]"#),
            session: session,
            agent: agent,
            deadline: Deadline(fromNow: .milliseconds(150)))
        #expect(timedOut.problem?.type == .deadlineReached)
        #expect(timedOut.problem?.effect == .unknown)

        // 2. Extension disconnects mid-RPC -> fails immediately instead of leaking continuation
        let inflight = Task {
            await desk.run(
                .parallel(profile: nil, tasksJSON: #"[{"url":"https://example.com"}]"#),
                session: session,
                agent: agent,
                deadline: Deadline(fromNow: .seconds(10)))
        }
        try await Task.sleep(for: .milliseconds(80))
        extEnd.shutdown()
        extEnd.close()
        let disconnected = await inflight.value
        #expect(disconnected.problem?.type == .outcomeUnknown)
        #expect(disconnected.problem?.effect == .unknown)

        serveTask.cancel()
    }
}
