// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// `computer end`: releases this conversation's apps now. Optional; the host releases them after a
/// minute without commands anyway.
struct End {
    let output: Output
    let shell: AgentShell
    let deadline: Deadline
    let session: SessionKey?

    func run() async -> Int32 {
        guard let app = AppInstall.enclosingThisExecutable() else { return output.fail(HostClient.notInsideApp) }
        let connection: HostConnection
        switch await HostClient(app: app, deadline: deadline, shell: shell).connect() {
        case .success(let connected): connection = connected
        case .failure(let problem): return output.fail(problem)
        }
        switch connection.call(.end(EndRequest(session: session)), expecting: EndReply.self, deadline: deadline) {
        case .failure(let problem):
            return output.fail(problem)
        case .success(let reply):
            output.result(reply, text: reply.output)
            return 0
        }
    }
}
