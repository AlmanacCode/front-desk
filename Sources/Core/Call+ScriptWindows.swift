// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

extension Call {
    /// Give each window its own process-bound handle, including untitled
    /// windows and duplicate titles. Listing does not switch or reserve them.
    func scriptWindows(_ run: inout Progress, handles: Bool) async throws -> ScriptAnswer {
        let focus = try currentFocus(run)
        let listings = try await AppFinder(engine: engine, mac: mac).windows(
            of: focus.app.pid, deadline: engineDeadline)
        guard handles else {
            return .done(value: .titles(titles: listings.map { PrivateText.redact($0.window.title) }), printed: false)
        }
        let rows = listings.map { listing -> JSONValue in
            let window = listing.window
            run.state.scriptWindows.update(with: window)
            return .object([
                "id": .number(Double(window.number)),
                "title": .string(PrivateText.redact(window.title)),
            ])
        }
        return .done(value: .json(value: .array(rows), text: ""), printed: false)
    }
}
