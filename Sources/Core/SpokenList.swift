// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

extension [String] {
    /// The names as a sentence reads them: "Mail", "Mail and Notes", "Mail, Notes and Slack". The
    /// menu and the `end` output both name apps this way.
    public var spokenList: String {
        guard let last else { return "" }
        guard count > 1 else { return last }
        return dropLast().joined(separator: ", ") + " and " + last
    }
}
