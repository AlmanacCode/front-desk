// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// `computer js`: sends code to the host, which runs it in this conversation's JavaScript, and
/// prints the result as a batch's is printed. `computer js --reset` forgets the variables.
struct Script {
    let output: Output
    let shell: AgentShell
    let deadline: Deadline
    let session: SessionKey?

    // MCP handles requests serially and shares one connection for its stdio lifetime.
    final class Channel {
        var connection: HostConnection?
    }

    var channel: Channel? = nil

    func evaluate(_ code: String) async -> Int32 {
        switch await evaluateReply(code) {
        case .failure(let problem): return output.fail(problem)
        case .success(let reply): return Run.show(reply, output)
        }
    }

    func forget() async -> Int32 {
        switch await forgetReply() {
        case .failure(let problem): return output.fail(problem)
        case .success(let reply):
            output.result(reply, text: reply.output)
            return 0
        }
    }

    func evaluateReply(_ code: String) async -> Result<RunReply, Problem> {
        await connect().flatMap { connection in
            let request = EvaluateRequest(session: session, shell: shell, deadline: deadline, code: code)
            return connection.call(.evaluate(request), expecting: RunReply.self)
        }
    }

    func forgetReply() async -> Result<ForgetReply, Problem> {
        await connect().flatMap { connection in
            connection.call(.forget(ForgetRequest(session: session)), expecting: ForgetReply.self)
        }
    }

    private func connect() async -> Result<HostConnection, Problem> {
        guard let app = AppInstall.enclosingThisExecutable() else { return .failure(HostClient.notInsideApp) }
        let result = await HostClient(app: app, deadline: deadline, shell: shell).connect(reusing: channel?.connection)
        switch result {
        case .success(let connection): channel?.connection = connection
        case .failure: channel?.connection = nil
        }
        return result
    }
}
