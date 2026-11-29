// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

struct LineBufferTests {
    @Test func nulDelimitedMessagesAcrossReads() throws {
        var buffer = LineBuffer(delimiter: 0)
        #expect(try buffer.append(Data([65, 10])) == [])
        #expect(try buffer.append(Data([66, 0, 67, 0])) == [Data([65, 10, 66]), Data([67])])
    }

    @Test func joinsChunksAndSplitsLines() throws {
        var buffer = LineBuffer()
        #expect(try buffer.append(Data("{\"a\":".utf8)).isEmpty)
        let lines = try buffer.append(Data("1}\n{\"b\":2}\n{\"c\"".utf8))
        #expect(lines.map { String(decoding: $0, as: UTF8.self) } == ["{\"a\":1}", "{\"b\":2}"])
        #expect(try buffer.append(Data(":3}\n".utf8)).map { String(decoding: $0, as: UTF8.self) } == ["{\"c\":3}"])
    }

    @Test func keepsUnicodeLineSeparatorsInsideALine() throws {
        var buffer = LineBuffer()
        let line = "{\"text\":\"a\u{2028}b\u{85}c\r\"}\n"
        #expect(try buffer.append(Data(line.utf8)).count == 1)
    }

    @Test func checksCompleteLinesEvenWhenTheNewlineArrivesInTheSameChunk() throws {
        var buffer = LineBuffer(maximumLineBytes: 8)
        #expect(try buffer.append(Data("01234567".utf8)).isEmpty)
        #expect(try buffer.append(Data("\n".utf8)).count == 1)
        #expect(throws: LineBuffer.LineTooLong.self) {
            try buffer.append(Data("012345678\n".utf8))
        }
    }

    @Test func refusesARunawayLine() {
        var buffer = LineBuffer(maximumLineBytes: 8)
        #expect(throws: LineBuffer.LineTooLong.self) {
            try buffer.append(Data("0123456789".utf8))
        }
    }
}
