// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import CoreGraphics
import Foundation
import PDFKit
import Testing
import Wire

@testable import Host

struct PDFAttachmentTests {
    private func fixture(in folder: URL, pages: Int) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "Résumé #1 (copy).pdf")
        var frame = CGRect(x: 0, y: 0, width: 200, height: 300)
        let context = try #require(CGContext(file as CFURL, mediaBox: &frame, nil))
        for i in 1...pages {
            frame.size.width = CGFloat(200 + i)
            context.beginPage(mediaBox: &frame)
            context.setFillColor(gray: 0.3, alpha: 1)
            context.fill(CGRect(x: 10, y: 10, width: 50, height: 30))
            context.endPage()
        }
        context.closePDF()
        return file
    }

    @Test func attachmentAccessExpiresEvenThoughTheRunnerPersists() async throws {
        let files = ScriptHarness.files()
        let path = try fixture(in: files.folder, pages: 2).path
        defer { remove(files.folder) }
        let stops = StopSwitch(file: nil, now: .now)
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        let runners = ScriptRunners(executable: ScriptHarness.runner, stops: stops)
        let request = EvaluateRequest(
            session: nil, shell: .other, deadline: Deadline(fromNow: .seconds(10)), code: "computer.pdf().pageCount")
        let plain = ScriptHarness.call(request, engine: FormEngine(), sessions: sessions, files: files)
        var attached = plain
        let pdf = PDFAttachment(path: path, files: files)
        attached.pdf = { try await pdf.process($0) }
        let allowed = await runners.evaluate(request.code, call: attached)
        #expect(allowed.value == .number(2))
        let missing = await runners.evaluate(request.code, call: plain)
        #expect(missing.problem?.type == .invalidCommand)
        var protection = ProtectedApps(ownBundleIDs: [])
        protection.add(.init(bundleID: "com.apple.Preview", name: "Preview"))
        await sessions.protect(protection)
        let blocked = await runners.evaluate("cua.pdf({pages:[1],export:true})", call: attached)
        #expect(blocked.problem?.type == .appProtected)
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: files.folder.path).filter { $0.hasSuffix(".pdf") }.count
                == 1)
        _ = await runners.forget(call: plain)
    }

    @Test func reorderedCopiesKeepDuplicatePagesIndependentAndLeaveTheOriginalAlone() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let source = try fixture(in: folder, pages: 15)
        defer { remove(folder) }
        let original = try Data(contentsOf: source)
        let attachment = PDFAttachment(path: source.path, files: SessionFiles(folder: folder))
        let read = try #require(PDFOptions([:]))
        let listing = try await attachment.process(read).data
        #expect(listing["pageCount"] == .number(15))
        #expect(listing["nextPage"] == .number(13))
        #expect(listing["pages"]?.arrayValue?.count == 12)
        let request = try #require(
            PDFOptions([
                "pages": .array([.number(14), .number(2), .number(14)]),
                "rotations": .array([.number(90), .number(-90), .number(0)]), "export": .bool(true),
            ]))
        let first = try await attachment.process(request).data
        let second = try await attachment.process(request).data
        #expect(first["path"] != second["path"])
        let url = URL(filePath: try #require(first["path"]?.stringValue))
        let output = try #require(CGPDFDocument(url as CFURL))
        #expect(output.numberOfPages == 3)
        let pages = (1...3).compactMap { output.page(at: $0) }
        #expect(pages.map { $0.getBoxRect(.mediaBox).width } == [214, 202, 214])
        #expect(pages.map(\.rotationAngle) == [90, 270, 0])
        #expect(try Data(contentsOf: source) == original)
        let invalid = try #require(PDFOptions(["pages": .array([.number(16)]), "export": .bool(true)]))
        await #expect(throws: Problem.self) { try await attachment.process(invalid) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 3)
    }

    @Test func rejectsFileSubstitutionAndDoesNotReopenThePathWithinAnEvaluation() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let source = try fixture(in: folder, pages: 1)
        defer { remove(folder) }
        let link = folder.appending(path: "alias.pdf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        let files = SessionFiles(folder: folder)
        let read = try #require(PDFOptions([:]))
        let alias = PDFAttachment(path: link.path, files: files)
        await #expect(throws: Problem.self) { try await alias.process(read) }
        let pdf = PDFAttachment(path: source.path, files: files)
        let original = try await pdf.process(read).data
        try Data("invalid".utf8).write(to: source, options: .atomic)
        #expect(try await pdf.process(read).data == original)
        let next = PDFAttachment(path: source.path, files: files)
        await #expect(throws: Problem.self) { try await next.process(read) }
    }

    @Test func selectionHasOneRotationPerExportedPageAndOneScanAtATime() {
        let page: JSONValue = .array([.number(1)])
        #expect(PDFOptions(["pages": .array([.number(1.5)])]) == nil)
        #expect(PDFOptions(["pages": .array([.number(0)])]) == nil)
        #expect(PDFOptions(["export": .bool(true)]) == nil)
        #expect(PDFOptions(["pages": page, "rotations": .array([.number(90)])]) == nil)
        #expect(PDFOptions(["pages": page, "rotations": .array([.number(45)]), "export": .bool(true)]) == nil)
        #expect(PDFOptions(["pages": page, "scan": .bool(true), "export": .bool(true)]) == nil)
        #expect(PDFOptions(["pages": .array([.number(1), .number(2)]), "scan": .bool(true)]) == nil)
        #expect(PDFOptions(["pages": page, "scan": .bool(true)]) != nil)
    }

    private func remove(_ folder: URL) {
        do { try FileManager.default.removeItem(at: folder) } catch {
            Issue.record("Could not remove temporary documents: \(error)")
        }
    }
}
