// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Wire

extension PDFAttachment {
    /// Draw a single bounded bitmap. Respect the page's own rotation and crop box.
    func scanPage(_ page: PDFPage) throws -> (image: ScriptImage, text: String) {
        let failure = Problem(.invalidCommand, detail: "Could not render that page. Read the saved text instead.")
        guard let ref = page.pageRef else { throw failure }
        let box = ref.getBoxRect(.cropBox)
        let side = max(box.width, box.height)
        guard side.isFinite, side > 0, box.width > 0, box.height > 0 else { throw failure }
        let rotated = !ref.rotationAngle.isMultiple(of: 180)
        let width = max(1, Int(((rotated ? box.height : box.width) / side * 1600).rounded()))
        let height = max(1, Int(((rotated ? box.width : box.height) / side * 1600).rounded()))
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw failure }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(frame)
        context.concatenate(ref.getDrawingTransform(.cropBox, rect: frame, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(ref)
        guard let image = context.makeImage() else { throw failure }
        let blocks = try ScreenOCR.recognize(
            image: image, viewportWidth: Double(width), viewportHeight: Double(height)
        ).get()
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, "public.jpeg" as CFString, 1, nil)
        else { throw failure }
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination), bytes.length <= WireCoding.maximumLineBytes / 2 * 3 / 4
        else { throw failure }
        let path = try save(bytes as Data, stem: "page", suffix: "jpg")
        let file = ScreenshotFile(path: path, width: width, height: height)
        return (ScriptImage(file: file, jpeg: bytes.base64EncodedString()), blocks.map(\.text).joined(separator: "\n"))
    }
}
