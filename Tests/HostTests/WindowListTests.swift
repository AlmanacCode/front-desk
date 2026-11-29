// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import CoreGraphics
import Foundation
import Testing

@testable import Host

struct WindowListTests {
    @Test func existenceUsesTheExactOwnerEvenWithoutWindowGeometry() {
        let owned: NSDictionary = [kCGWindowNumber: 70, kCGWindowOwnerPID: 7]
        let anonymous: NSDictionary = [kCGWindowNumber: 70]
        #expect(WindowList.exists(70, ownedBy: 7, in: [owned]) == true)
        #expect(WindowList.exists(70, ownedBy: 8, in: [owned]) == false)
        #expect(WindowList.exists(70, ownedBy: nil, in: [anonymous]) == true)
        #expect(WindowList.exists(70, ownedBy: 7, in: [anonymous]) == nil)
        #expect(WindowList.exists(70, ownedBy: 7, in: nil) == nil)
        #expect(WindowList.exists(70, ownedBy: 7, in: []) == false)
        #expect(WindowList.exists(71, ownedBy: 7, in: [owned]) == nil)
    }
}
