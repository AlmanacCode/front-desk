// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

struct LineBufferTests {
    @Test func joinsChunksAndSplitsLines() throws {
        var buffer = LineBuffer()
        #expect(try buffer.append(Data("{\"a\":".utf8)).isEmpty)
        let lines = try buffer.append(Data("1}\n{\"b\":2}\n{\"c\"".utf8))
        #expect(lines.map { String(decoding: $0, as: UTF8.self) } == ["{\"a\":1}", "{\"b\":2}"])
        #expect(try buffer.append(Data(":3}\n".utf8)).map { String(decoding: $0, as: UTF8.self) } == ["{\"c\":3}"])
    }

    @Test func handlesSlicedChunksAndEmptyLinesAtTheLimit() throws {
        var buffer = LineBuffer(maximumLineBytes: 4)
        #expect(try buffer.append(Data("xxab".utf8).dropFirst(2)).isEmpty)
        let lines = try buffer.append(Data("xxcd\n\ne".utf8).dropFirst(2))
        #expect(lines == [Data("abcd".utf8), Data()])
        #expect(try buffer.append(Data("\n".utf8)) == [Data("e".utf8)])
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
