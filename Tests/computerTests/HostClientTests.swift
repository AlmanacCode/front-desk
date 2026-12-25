// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import computer

struct HostClientTests {
    /// Refused before anything opens: a background launch of a download can put Gatekeeper on screen.
    @Test func aCopyOutsideApplicationsIsInTheWrongLocation() async {
        let app = AppInstall(bundle: URL(filePath: "/Volumes/Front Desk/Front Desk.app"), bundleID: "test.nowhere")
        let client = HostClient(app: app, deadline: Deadline(fromNow: .seconds(1)), shell: .other)
        guard case .failure(let problem) = await client.connect() else {
            Issue.record("a copy on a disk image was opened")
            return
        }
        #expect(problem.type == .wrongLocation)
        #expect(problem.exitStatus == 77)
        #expect(problem.detail.contains("/Volumes/Front Desk/Front Desk.app"))
        #expect(problem.detail.hasSuffix(InstalledApp.moveInstruction))
    }
}
