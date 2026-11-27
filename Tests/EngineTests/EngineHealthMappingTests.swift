// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Engine

/// The adapter's mapping, against replies recorded from cua-driver 0.63.1 run in embedded mode
/// from a terminal inside T3 Code: so macOS named T3 Code, not the host, as responsible.
struct EngineHealthMappingTests {
    @Test func readsVersionAndCommit() throws {
        let health = try CuaDriverEngine.health(
            report: try recorded("health_report-0.63.1"),
            permissions: try recorded("check_permissions-0.63.1"),
            hostBundleID: "com.usealmanac.computeruse.dev")
        #expect(health.version == "0.63.1")
        #expect(health.commit == "4d1444cc28b298ec2abb5516de312089b3740fc7")
    }

    @Test func attributionFollowsTheResponsibleProcess() throws {
        let report = try recorded("health_report-0.63.1")
        let permissions = try recorded("check_permissions-0.63.1")
        let ours = try CuaDriverEngine.health(
            report: report, permissions: permissions, hostBundleID: "com.usealmanac.computeruse.dev")
        let terminals = try CuaDriverEngine.health(
            report: report, permissions: permissions, hostBundleID: "com.t3tools.t3code")
        #expect(!ours.attributedToHost)
        #expect(terminals.attributedToHost)
    }

    @Test func aReportWithoutABuildIsUnavailable() {
        #expect(throws: (any Error).self) {
            try CuaDriverEngine.health(
                report: .object([:]), permissions: .object([:]), hostBundleID: "com.usealmanac.computeruse.dev")
        }
    }

    /// The `result` of a recorded MCP reply.
    private func recorded(_ name: String) throws -> JSONValue {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Replies/\(name).json")
        let reply = try JSONDecoder().decode(JSONValue.self, from: try Data(contentsOf: url))
        return try #require(reply["result"])
    }
}
