// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import CoreGraphics
import Foundation
import ImageIO
import Vision
import Wire

/// On-device Apple Neural Engine text recognition for canvas, PDF, and pixel-only surfaces.
/// Runs offline via Vision.framework (~15-40ms) with zero API keys and zero vision tokens.
enum ScreenOCR {
    struct Block: Sendable, Equatable, Codable {
        let text: String
        let x: Double
        let y: Double
        let width: Double
        let height: Double
        let confidence: Double
    }

    static func recognize(
        imageData: Data,
        viewportWidth: Double,
        viewportHeight: Double
    ) -> Result<[Block], Problem> {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
            let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            return .failure(Problem(.internalError, detail: "Could not decode screenshot bytes for on-device OCR."))
        }
        return recognize(image: cgImage, viewportWidth: viewportWidth, viewportHeight: viewportHeight)
    }

    static func recognize(
        image: CGImage,
        viewportWidth: Double,
        viewportHeight: Double
    ) -> Result<[Block], Problem> {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return .failure(Problem(.internalError, detail: "On-device text recognition failed."))
        }

        let recognized = request.results ?? []
        let width = max(1.0, viewportWidth)
        let height = max(1.0, viewportHeight)
        var blocks: [Block] = []
        blocks.reserveCapacity(recognized.count)
        for item in recognized {
            guard let top = item.topCandidates(1).first else { continue }
            let trimmed = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            let box = item.boundingBox
            let centerX = box.midX * width
            let centerY = (1.0 - box.midY) * height
            blocks.append(
                Block(
                    text: trimmed,
                    x: (centerX * 10).rounded() / 10,
                    y: (centerY * 10).rounded() / 10,
                    width: (box.width * width * 10).rounded() / 10,
                    height: (box.height * height * 10).rounded() / 10,
                    confidence: (Double(top.confidence) * 100).rounded() / 100))
        }
        // Sort reading order: top-to-bottom, then left-to-right.
        blocks.sort { lhs, rhs in
            if abs(lhs.y - rhs.y) > 12 { return lhs.y < rhs.y }
            return lhs.x < rhs.x
        }
        return .success(blocks)
    }

    /// Finds the best matching OCR block for a text query (exact -> prefix -> substring).
    static func findMatch(_ query: String, in blocks: [Block]) -> Block? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return nil }
        var bestBlock: Block?
        var bestScore = -1.0
        for block in blocks {
            let hay = block.text.lowercased()
            let score: Double
            if hay == needle {
                score = 100 + block.confidence
            } else if hay.hasPrefix(needle) {
                score = 85 + block.confidence
            } else if hay.contains(needle) {
                score = 70 + block.confidence
            } else {
                continue
            }
            if score > bestScore {
                bestScore = score
                bestBlock = block
            }
        }
        return bestBlock
    }
}
