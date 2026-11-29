// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Wire

/// `computer doctor`: asks the host what is missing and prints its answer. Works before setup is
/// finished, and says plainly when Front Desk is not running at all.
struct Doctor {
    let output: Output
    let shell: AgentShell
    let deadline: Deadline

    /// Runs the check and returns the exit status: 0 when agents can use apps now, 77 when the user
    /// must turn something on, 69 when part of Front Desk is not working.
    func run() async -> Int32 {
        guard let app = AppInstall.enclosingThisExecutable() else { return output.fail(HostClient.notInsideApp) }
        let connection: HostConnection
        switch await HostClient(app: app, deadline: deadline, shell: shell).connect() {
        case .success(let connected): connection = connected
        case .failure(let problem): return output.fail(problem)
        }
        switch connection.call(
            .doctor(DoctorRequest(deadline: deadline, commandOnPath: Self.commandOnPath)), expecting: DoctorReport.self,
            deadline: deadline)
        {
        case .failure(let problem):
            return output.fail(problem)
        case .success(let report):
            output.result(report, text: report.output)
            if report.isReady { return 0 }
            return report.permissions.contains { $0.permission == .accessibility && !$0.granted } ? 77 : 69
        }
    }
    private static var commandOnPath: String {
        let environment = ProcessInfo.processInfo.environment
        for part in (environment["PATH", default: String()]).components(separatedBy: ":") {
            let directory = part.isEmpty ? FileManager.default.currentDirectoryPath : part
            let path = URL(filePath: directory).appending(path: "computer").standardizedFileURL.path
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return ""
    }
}
