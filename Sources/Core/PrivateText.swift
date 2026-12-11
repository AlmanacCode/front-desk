// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation

/// Removes likely credentials from text sent to agents while keeping the title and URL recognizable.
public enum PrivateText {
    private static let marker = "[redacted]"
    private static let secretKeys: Set<String> = [
        "accesskey", "apikey", "authorization", "auth", "authcode", "authtoken", "bearer", "clientsecret",
        "credential", "credentials", "idtoken", "key", "password", "refreshtoken", "secret", "session", "sessionid",
        "sessionkey", "signature", "token",
    ]

    private static let assignments = pattern(#"[?&#]([^?&#=\s]+)=([^&#\s"'<>]*)"#)
    private static let bearer = pattern(#"(?i)(\bBearer\s+)[A-Za-z0-9._~+/=-]+"#)
    private static let jwt = pattern(#"\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#)
    private static let opaque = pattern(
        #"(?<![A-Za-z0-9_-])(?=[A-Za-z0-9_-]*[0-9])(?=[A-Za-z0-9_-]*[A-Za-z])[A-Za-z0-9_-]{28,}(?![A-Za-z0-9_-])"#)

    public static func redact(_ text: String) -> String {
        let bytes = text.utf8
        guard bytes.count >= 7 else { return text }
        // Below the opaque-token length, an ASCII match needs an assignment, a JWT dot,
        // or the initial B in Bearer. Let ICU handle all non-ASCII case folding.
        if bytes.count < 28 {
            let candidate = bytes.contains { byte in
                switch byte {
                case UInt8(ascii: "="), UInt8(ascii: "."), UInt8(ascii: "B"), UInt8(ascii: "b"), 128...255: true
                default: false
                }
            }
            if !candidate { return text }
        }
        var clean = text
        let range = NSRange(text.startIndex..., in: text)
        let matches = text.contains("=") ? assignments.matches(in: text, range: range) : []
        for match in matches.reversed() {
            guard let key = Range(match.range(at: 1), in: text),
                let value = Range(match.range(at: 2), in: clean), !clean[value].isEmpty
            else { continue }
            let raw = String(text[key])
            let normalized = (raw.removingPercentEncoding ?? raw).lowercased().filter(\.isLetter)
            if secretKeys.contains(normalized) || normalized.hasSuffix("token") {
                clean.replaceSubrange(value, with: marker)
            }
        }
        for (expression, replacement) in [(bearer, "$1" + marker), (jwt, marker), (opaque, marker)] {
            clean = expression.stringByReplacingMatches(
                in: clean, range: NSRange(clean.startIndex..., in: clean), withTemplate: replacement)
        }
        return clean
    }

    public static func containsSecret(_ text: String) -> Bool { redact(text) != text }

    private static func pattern(_ expression: String) -> NSRegularExpression {
        do { return try NSRegularExpression(pattern: expression) } catch {
            preconditionFailure("Invalid private text pattern")
        }
    }
}
