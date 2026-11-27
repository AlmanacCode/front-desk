// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

struct DeadlineTests {
    @Test func survivesAJSONRoundTripExactly() throws {
        let deadline = Deadline(millisecondsSince1970: 1_795_694_409_500)
        let decoded = try WireCoding.decode(Deadline.self, from: try JSONEncoder().encode(deadline))
        #expect(decoded == deadline)
    }

    @Test func hasNothingLeftOncePassed() {
        #expect(Deadline(millisecondsSince1970: 0).remaining == .zero)
    }
}
