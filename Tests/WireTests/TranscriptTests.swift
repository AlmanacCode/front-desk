// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

/// The golden transcripts are the wire contract: each file is request and reply lines in turn,
/// exactly as they cross the socket. Every line must decode to its typed message and encode back
/// to the same bytes, so neither side can drift without a test failing.
struct TranscriptTests {
    static let files: [String] = {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? []
        return names.filter { $0.hasSuffix(".jsonl") }.sorted()
    }()

    static let directory = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Transcripts")

    @Test func transcriptsExist() {
        #expect(!Self.files.isEmpty)
    }

    @Test(arguments: files)
    func everyLineRoundTrips(_ file: String) throws {
        let text = try String(contentsOf: Self.directory.appending(path: file), encoding: .utf8)
        let lines = text.split(separator: "\n").map { Data($0.utf8) }
        try #require(lines.count.isMultiple(of: 2), "\(file) must alternate request and reply lines")
        for index in stride(from: 0, to: lines.count, by: 2) {
            let request = try WireCoding.decode(RequestEnvelope.self, from: lines[index])
            try expectSameBytes(request, lines[index], file)
            switch request.request.method {
            case .hello: try expectSameBytes(decodeReply(HelloReply.self, lines[index + 1]), lines[index + 1], file)
            case .doctor: try expectSameBytes(decodeReply(DoctorReport.self, lines[index + 1]), lines[index + 1], file)
            case .end: try expectSameBytes(decodeReply(EndReply.self, lines[index + 1]), lines[index + 1], file)
            case .run, .evaluate:
                try expectSameBytes(decodeReply(RunReply.self, lines[index + 1]), lines[index + 1], file)
            case .browser:
                try expectSameBytes(decodeReply(BrowserReply.self, lines[index + 1]), lines[index + 1], file)
            case .forget: try expectSameBytes(decodeReply(ForgetReply.self, lines[index + 1]), lines[index + 1], file)
            case .setup: try expectSameBytes(decodeReply(SetupReply.self, lines[index + 1]), lines[index + 1], file)
            }
        }
    }

    /// Code mode's transcripts also hold the exchange between the host and the session's runner, one
    /// tagged line each: `cli` (a request), `host` and `runner` (the exchange), `reply`.
    static let scriptFiles: [String] = {
        let folder = directory.appending(path: "js").path(percentEncoded: false)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.filter { $0.hasSuffix(".jsonl") }.sorted()
    }()

    @Test func scriptTranscriptsExist() {
        #expect(Self.scriptFiles.count >= 4)
    }

    @Test(arguments: scriptFiles)
    func everyScriptLineRoundTrips(_ file: String) throws {
        let text = try String(contentsOf: Self.directory.appending(path: "js/\(file)"), encoding: .utf8)
        for line in text.split(separator: "\n").map({ Data($0.utf8) }) {
            let tagged = try WireCoding.decode(ScriptTranscriptLine.self, from: line)
            try expectSameBytes(tagged, line, file)
        }
    }

    private func decodeReply<Value>(_ type: Value.Type, _ line: Data) throws -> ReplyEnvelope<Value> {
        try WireCoding.decode(ReplyEnvelope<Value>.self, from: line)
    }

    private func expectSameBytes(_ message: some Encodable, _ line: Data, _ file: String) throws {
        var encoded = try WireCoding.encodeLine(message)
        encoded.removeLast()
        #expect(
            String(decoding: encoded, as: UTF8.self) == String(decoding: line, as: UTF8.self),
            "\(file): a line changed in a round trip")
    }
}
