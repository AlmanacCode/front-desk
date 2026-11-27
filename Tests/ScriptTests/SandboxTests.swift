// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

/// The runner's walls, on a copy signed the way build-app signs it (ad hoc here): App Sandbox and
/// hardened runtime, with no JIT entitlement.
@Suite(.serialized)
struct SandboxTests {
    static let entitlements = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "resources/script.entitlements")

    /// A signed copy of this build's runner, in a folder of its own.
    static func signedRunner() throws -> URL {
        let identity = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appending(path: "cu-sandbox-\(identity)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: "computer-use-script")
        try FileManager.default.copyItem(at: FakeHost.runnerPath, to: copy)
        let status = try run(
            "/usr/bin/codesign",
            [
                "--force", "--sign", "-", "--options", "runtime", "--identifier",
                // App Sandbox associates its container with the code-signing identifier.
                // A rebuilt ad hoc signature under a reused identifier needs interactive consent.
                "com.usealmanac.computeruse.test.script.\(identity)",
                "--entitlements", entitlements.path(percentEncoded: false),
                copy.path(percentEncoded: false),
            ]
        ).status
        #expect(status == 0)
        return copy
    }

    private static func removeSignedRunner(_ runner: URL) {
        do {
            try FileManager.default.removeItem(at: runner.deletingLastPathComponent())
        } catch {
            Issue.record("Could not remove sandbox test executable: \(error)")
        }
    }

    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    @Test func everyEscapeIsRefused() throws {
        let runner = try Self.signedRunner()
        defer { Self.removeSignedRunner(runner) }
        let (status, output) = try Self.run(runner.path(percentEncoded: false), ["--check-sandbox"])
        #expect(status == 0, "\(output)")
        #expect(output.components(separatedBy: "refused: ").count == 5, "\(output)")
    }

    /// The check itself is not a formality: without the sandbox it fails.
    @Test func withoutTheSandboxTheCheckFails() throws {
        let (status, output) = try Self.run(FakeHost.runnerPath.path(percentEncoded: false), ["--check-sandbox"])
        #expect(status == 1)
        #expect(output.contains("ALLOWED: list the user's home folder"))
        // The process limit holds even without the sandbox.
        #expect(output.contains("refused: start a program"))
    }

    @Test func theRunnerHasAppSandboxAndNothingElse() throws {
        let data = try Data(contentsOf: Self.entitlements)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Bool]
        #expect(plist == ["com.apple.security.app-sandbox": true])
        let runner = try Self.signedRunner()
        defer { Self.removeSignedRunner(runner) }
        let signed = try Self.run(
            "/usr/bin/codesign", ["-d", "--entitlements", "-", "--xml", runner.path(percentEncoded: false)]
        ).output
        #expect(signed.contains("com.apple.security.app-sandbox"))
        #expect(!signed.contains("allow-jit"))
    }

    /// JavaScriptCore runs under hardened runtime without the JIT entitlement: it falls back to its
    /// interpreter.
    @Test func codeRunsInsideTheSandboxWithoutJIT() async throws {
        let runner = try Self.signedRunner()
        defer { Self.removeSignedRunner(runner) }
        let host = try FakeHost(executable: runner)
        let evaluation = await host.evaluate("let total = 0\nfor (let i = 0; i < 100000; i++) total += i\ntotal")
        #expect(evaluation.value == .number(4_999_950_000))
        await host.end()
    }
}
