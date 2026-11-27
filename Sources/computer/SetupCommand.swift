// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// `computer setup`: asks Front Desk to open setup on the user's screen, and returns at once.
struct SetupCommand {
    let output: Output
    let shell: AgentShell
    let deadline: Deadline

    func run() async -> Int32 {
        guard let app = AppInstall.enclosingThisExecutable() else { return output.fail(HostClient.notInsideApp) }
        let connection: HostConnection
        switch await HostClient(app: app, deadline: deadline, shell: shell).connect() {
        case .success(let connected): connection = connected
        case .failure(let problem): return output.fail(problem)
        }
        switch connection.call(.setup(SetupRequest()), expecting: SetupReply.self) {
        case .failure(let problem):
            return output.fail(problem)
        case .success(let reply):
            output.result(reply, text: reply.output)
            return 0
        }
    }
}
