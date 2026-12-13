// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import CryptoKit
import Darwin
import Foundation
import PDFKit
import Wire

/// One immutable snapshot for one evaluation. No app launch, file picker or in-place edits.
actor PDFAttachment {
    private struct Snapshot {
        let document: PDFDocument
        let bytes: Data
        let hash: String
    }

    private let path: String
    private let outputPath: String?
    private let beforeSave: @Sendable () async throws -> Void
    private var published = false
    private var snapshot: Snapshot?
    private let files: SessionFiles
    private var bytesLeft = PDFAttachment.limit
    private static let limit = 32 * 1024 * 1024
    private static let unreadable = Problem(
        .invalidCommand, detail: "Attach a regular local PDF up to 32 MiB without a password or symbolic link.")

    init(
        path: String, files: SessionFiles, output: String? = nil,
        beforeSave: @escaping @Sendable () async throws -> Void = {}
    ) {
        self.outputPath = output
        self.beforeSave = beforeSave
        self.path = path
        self.files = files
    }

    /// Bound generated artifacts across all PDF calls within one evaluation, including loops.
    func save(_ data: Data, stem: String, suffix: String) throws -> String {
        try checkBudget(data)
        let file = files.newFile(stem, extension: suffix)
        do {
            try files.prepare()
            try data.write(to: file, options: .withoutOverwriting)
        } catch let error as CocoaError where error.code == .fileWriteOutOfSpace {
            throw Problem(.diskFull, detail: "Could not save the temporary copy. Free up disk space.")
        } catch {
            throw Problem(.internalError, detail: "Could not save a temporary file. Check session storage.")
        }
        bytesLeft -= data.count
        return file.path(percentEncoded: false)
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func load() throws -> Snapshot {
        if let snapshot { return snapshot }
        guard DocumentTarget(path) != nil, !path.utf8.contains(0) else { throw Self.unreadable }
        let url = URL(filePath: path, directoryHint: .notDirectory)
        let values = try url.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey, .volumeIsLocalKey, .isUbiquitousItemKey,
            .fileSizeKey,
        ])
        guard values.isRegularFile == true, values.isSymbolicLink != true, values.isAliasFile != true,
            values.volumeIsLocal == true, values.isUbiquitousItem != true, let size = values.fileSize,
            (1...Self.limit).contains(size)
        else { throw Self.unreadable }
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Self.unreadable }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size == size,
            let bytes = try file.read(upToCount: Self.limit + 1), bytes.count == size,
            let pdf = PDFDocument(data: bytes), !pdf.isEncrypted, pdf.pageCount > 0
        else { throw Self.unreadable }
        let result = Snapshot(document: pdf, bytes: bytes, hash: Self.digest(bytes))
        snapshot = result
        return result
    }

    func process(_ options: PDFOptions) async throws -> (data: JSONValue, image: ScriptImage?) {
        guard options.valid else { throw Problem(.invalidCommand, detail: "Check the page selection and rotations.") }
        if published && options.export { throw PDFDestination.occupied }
        let input: Snapshot
        do { input = try load() } catch { throw Self.unreadable }
        if let expected = options.ifMatch, expected != input.hash {
            throw Problem(
                .fileChanged,
                detail: "The attached PDF differs from the earlier read. Inspect it again before selecting pages.")
        }
        let source = input.document
        let count = source.pageCount
        if options.wholeFile {
            let saved = try await export(input.bytes)
            return (
                .object([
                    "path": .string(saved), "temporary": .bool(outputPath == nil),
                    "sha256": .string(input.hash), "pageCount": .number(Double(count)),
                ]), nil
            )
        }
        let pages = options.pages ?? Array(1...min(12, count))
        guard pages.allSatisfy({ (1...count).contains($0) }) else {
            throw Problem(.invalidCommand, detail: "Choose pages between 1 and \(count).")
        }
        let output = options.export ? PDFDocument() : nil
        var records: [JSONValue] = []
        var remaining = 100_000
        var image: ScriptImage?
        for (index, number) in pages.enumerated() {
            guard let page = source.page(at: number - 1) else { throw Self.unreadable }
            var rotation = page.rotation
            if let output {
                guard let copy = page.copy() as? PDFPage else { throw Self.unreadable }
                if let turns = options.rotations {
                    rotation = ((rotation % 360) + (turns[index] % 360) + 720) % 360
                }
                copy.rotation = rotation
                output.insert(copy, at: index)
            }
            let text: String
            if options.scan {
                let scan = try scanPage(page)
                image = scan.image
                text = scan.text
            } else {
                text = remaining > 0 ? (page.string ?? String()) : String()
            }
            let limit = min(remaining, 12_000)
            let truncated = remaining == 0 || text.utf8.count > limit
            var end = text.utf8.prefix(limit).endIndex
            while end.samePosition(in: text.unicodeScalars) == nil {
                text.utf8.formIndex(before: &end)
            }
            let excerpt = String(text.unicodeScalars[..<end])
            remaining -= excerpt.utf8.count
            records.append(
                .object([
                    "page": .number(Double(number)), "rotation": .number(Double(rotation)),
                    "text": .string(excerpt), "truncated": .bool(truncated),
                ]))
        }
        var result: [String: JSONValue] = ["pageCount": .number(Double(count)), "pages": .array(records)]
        result["sha256"] = .string(input.hash)
        if options.pages == nil, pages.count < count { result["nextPage"] = .number(Double(pages.count + 1)) }
        if let output {
            guard let data = output.dataRepresentation(), data.count <= Self.limit,
                PDFDocument(data: data)?.pageCount == pages.count
            else { throw Problem(.invalidCommand, detail: "Could not create this PDF copy. Export fewer pages.") }
            result["sha256"] = .string(Self.digest(data))
            result["path"] = .string(try await export(data))
            result["temporary"] = .bool(outputPath == nil)
        }
        if let image {
            result["imagePath"] = .string(image.file.path)
            result["ocr"] = .bool(true)
        }
        return (.object(result), image)
    }

    private func checkBudget(_ data: Data) throws {
        guard data.count <= bytesLeft else {
            throw Problem(.invalidCommand, detail: "The generated files would exceed 32 MiB. Export fewer pages.")
        }
    }

    private func export(_ data: Data) async throws -> String {
        guard let outputPath else { return try save(data, stem: "pages", suffix: "pdf") }
        try checkBudget(data)
        let destination = PDFDestination(path: outputPath, sessionRoot: files.folder.deletingLastPathComponent())
        try await destination.publish(data, beforeSave: beforeSave)
        published = true
        bytesLeft -= data.count
        return outputPath
    }
}
