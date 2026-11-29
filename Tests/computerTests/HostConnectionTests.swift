// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
import Foundation
import Testing
import Wire

@testable import computer

struct HostConnectionTests {
    private func withPair(_ test: (HostConnection, Descriptor) throws -> Void) throws {
        var pair = [Int32](repeating: -1, count: 2)
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        let peer = Descriptor(pair[1])
        defer { peer.close() }
        try test(HostConnection(descriptor: pair[0]), peer)
    }

    private func reply(_ id: Int) throws -> Data {
        try WireCoding.encodeLine(ReplyEnvelope(id: id, outcome: .success(ForgetReply(output: "forgot"))))
    }

    @Test func unusableRepliesRetireTheConnection() throws {
        for packet in [try reply(2), try reply(1) + reply(2), try reply(1) + Data("{".utf8)] {
            try withPair { connection, peer in
                try #require(peer.writeAll(packet))
                let result = connection.call(
                    .forget(ForgetRequest(session: nil)), expecting: ForgetReply.self,
                    deadline: Deadline(fromNow: .seconds(1)))
                guard case .failure(let problem) = result else {
                    Issue.record("An invalid reply was accepted")
                    return
                }
                #expect(problem.type == .outcomeUnknown)
                #expect(problem.effect == .unknown)
                #expect(!connection.canReuse)
            }
        }
    }

    @Test func quitMarkerBlocksEvenAnOpenConnection() async throws {
        let app = AppInstall(bundle: URL(filePath: "/Applications/Fixture.app"), bundleID: UUID().uuidString)
        let paths = HostPaths(bundleID: app.bundleID)
        try FileManager.default.createDirectory(at: paths.supportDirectory, withIntermediateDirectories: false)
        defer { _ = try? FileManager.default.removeItem(at: paths.supportDirectory) }
        try Data().write(to: paths.quitMarker)
        var pair = [Int32](repeating: -1, count: 2)
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        defer { close(pair[1]) }
        let deadline = Deadline(fromNow: .seconds(1))
        let existing = HostConnection(descriptor: pair[0])
        let result = await HostClient(app: app, deadline: deadline, shell: .codex).connect(reusing: existing)
        guard case .failure(let problem) = result else {
            Issue.record("Reused a connection after Quit")
            return
        }
        #expect(problem.type == .userStopped)
    }

    @Test func renewChecksIdleSocketAndUsesNewDeadline() throws {
        try withPair { connection, peer in
            try #require(peer.writeAll(try reply(1)))
            _ = try connection.call(
                .forget(ForgetRequest(session: nil)), expecting: ForgetReply.self,
                deadline: Deadline(fromNow: .seconds(1))
            ).get()
            try #require(connection.canReuse)
            let result = connection.call(
                .forget(ForgetRequest(session: nil)), expecting: ForgetReply.self,
                deadline: Deadline(millisecondsSince1970: 0))
            #expect(throws: Problem.self) { try result.get() }
        }
        try withPair { connection, peer in
            peer.shutdown()
            #expect(!connection.canReuse)
        }
    }
}
