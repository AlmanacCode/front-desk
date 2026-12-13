// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// Only page selections cross the sandbox boundary. The caller supplies the file separately.
public struct PDFOptions: Sendable, Codable, Equatable {
    public let pages: [Int]?
    public let rotations: [Int]?
    public let export: Bool
    public let scan: Bool
    public let wholeFile: Bool
    public let ifMatch: String?

    public init?(_ fields: [String: JSONValue]) {
        func numbers(_ key: String) -> [Int]? {
            guard let values = fields[key]?.arrayValue, (1...100).contains(values.count) else { return nil }
            let ints = values.compactMap { $0.numberValue.flatMap(Int.init(exactly:)) }
            return ints.count == values.count ? ints : nil
        }
        wholeFile = fields["pages"]?.stringValue == "all"
        ifMatch = fields["ifMatch"]?.stringValue?.lowercased()
        pages = numbers("pages")
        rotations = numbers("rotations")
        export = fields["export"]?.boolValue ?? false
        scan = fields["scan"]?.boolValue ?? false
        guard fields["scan"] == nil || fields["scan"]?.boolValue != nil,
            fields["export"] == nil || fields["export"]?.boolValue != nil,
            fields["pages"] == nil || pages != nil || wholeFile,
            fields["ifMatch"] == nil || ifMatch != nil,
            fields["rotations"] == nil || rotations != nil, valid
        else { return nil }
    }

    /// The host checks the decoded wire request too, before using any page index.
    public var valid: Bool {
        if let ifMatch, ifMatch.utf8.count != 64 || !ifMatch.allSatisfy({ $0.isASCII && $0.isHexDigit }) {
            return false
        }
        if wholeFile { return export && pages == nil && rotations == nil && !scan }
        if scan && (export || pages?.count != 1) { return false }
        if let pages {
            guard (1...100).contains(pages.count), pages.allSatisfy({ $0 > 0 }) else { return false }
        } else if export {
            return false
        }
        guard let rotations else { return true }
        return export && rotations.count == pages?.count && rotations.allSatisfy { $0.isMultiple(of: 90) }
    }
}
