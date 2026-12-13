// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Wire

/// `computer js`: sends code to the host, which runs it in this conversation's JavaScript, and
/// prints the result as a batch's is printed. `computer js --reset` forgets the variables.
final class Script {
    let output: Output
    let shell: AgentShell
    let session: SessionKey?
    private var connection: HostConnection?
    private lazy var app = AppInstall.enclosingThisExecutable()

    init(output: Output, shell: AgentShell, session: SessionKey?) {
        self.output = output
        self.shell = shell
        self.session = session
    }

    func evaluate(_ code: String, deadline: Deadline, pdf: String?, pdfOutput: String?) async -> Int32 {
        switch await evaluateReply(code, deadline: deadline, pdf: pdf, pdfOutput: pdfOutput) {
        case .failure(let problem): return output.fail(problem)
        case .success(let reply): return Run.show(reply, output)
        }
    }

    func forget(deadline: Deadline) async -> Int32 {
        switch await forgetReply(deadline: deadline) {
        case .failure(let problem): return output.fail(problem)
        case .success(let reply):
            output.result(reply, text: reply.output)
            return 0
        }
    }

    func evaluateReply(
        _ code: String, deadline: Deadline, pdf: String?, pdfOutput: String?
    ) async -> Result<RunReply, Problem> {
        let request = EvaluateRequest(
            session: session, shell: shell, deadline: deadline.earlier(by: Timing.replyGrace), code: code, pdf: pdf,
            pdfOutput: pdfOutput)
        return await call(.evaluate(request), expecting: RunReply.self, deadline: deadline)
    }

    func forgetReply(deadline: Deadline) async -> Result<ForgetReply, Problem> {
        await call(.forget(ForgetRequest(session: session)), expecting: ForgetReply.self, deadline: deadline)
    }

    func releaseIfConnected() async {
        guard let connection, connection.isOpen else { return }
        let deadline = Deadline(fromNow: Timing.mcpCleanup)
        _ = connection.call(.forget(ForgetRequest(session: session)), expecting: ForgetReply.self, deadline: deadline)
        if connection.isOpen {
            _ = connection.call(.end(EndRequest(session: session)), expecting: EndReply.self, deadline: deadline)
        }
    }

    private func call<Value: Sendable & Equatable & Codable>(
        _ request: Request, expecting: Value.Type, deadline: Deadline
    ) async -> Result<Value, Problem> {
        await connect(deadline: deadline).flatMap { connection in
            let result = connection.call(request, expecting: Value.self, deadline: deadline)
            // Close a failed connection immediately so pending host work sees the disconnect.
            if !connection.isOpen { self.connection = nil }
            return result
        }
    }

    private func connect(deadline: Deadline) async -> Result<HostConnection, Problem> {
        guard let app else { return .failure(HostClient.notInsideApp) }
        let quit = HostPaths(bundleID: app.bundleID).quitMarker
        if let connection, connection.isOpen {
            guard !FileManager.default.fileExists(atPath: quit.path(percentEncoded: false)) else {
                self.connection = nil
                return .failure(HostClient.userQuit)
            }
            return .success(connection)
        }
        connection = nil
        // Only reconnect before sending the next request. A lost reply may follow real input.
        return await HostClient(app: app, deadline: deadline, shell: shell).connect().map {
            connection = $0
            return $0
        }
    }
}
