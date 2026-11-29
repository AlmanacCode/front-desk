// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

struct JSONValueTests {
    @Test func numericAndBooleanLookingTextKeepsItsOriginalKind() throws {
        let data = Data(#"["true",true,"1",1,"null",null,{"x":-0.011228124005655466}]"#.utf8)
        let values = try WireCoding.decode(JSONValue.self, from: data)
        #expect(
            values
                == .array([
                    .string("true"), .bool(true), .string("1"), .number(1), .string("null"), .null,
                    .object(["x": .number(-0.011228124005655466)]),
                ]))
    }
}
