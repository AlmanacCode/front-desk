// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Foundation

/// Advice for agents about one app, written by us for apps we tested, one Markdown file per app
/// named by bundle ID. An agent gets an app's instructions once per session, before the first
/// output for that app, inside `<front_desk_guide>`, and again with `state --full`.
/// Instructions advise; they are never a safety control.
public struct AppInstructions: Sendable {
    private let texts: [String: String]

    public init(texts: [String: String]) {
        self.texts = texts
    }

    /// Every `<bundle id>.md` in `folder`, plus `browser.md` for browser-wide advice.
    public init(folder: URL) {
        var texts: [String: String] = [:]
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
        } catch {
            Log.sessions.error("No app instructions: \(error, privacy: .public)")
            names = []
        }
        for name in names where name.hasSuffix(".md") {
            do {
                let text = try String(contentsOf: folder.appending(path: name), encoding: .utf8)
                texts[String(name.dropLast(3))] = text.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                Log.sessions.error("Unreadable app instructions \(name, privacy: .public): \(error, privacy: .public)")
            }
        }
        self.texts = texts
    }

    /// The block printed before an app's output, or nil when we have none for the app.
    public func block(for bundleID: String) -> String? {
        let browser = Self.browsers.contains(bundleID) ? texts["browser"] : nil
        let available = [texts[bundleID], browser].compactMap { $0 }
        guard !available.isEmpty else { return nil }
        return "<\(Self.tag)>\n\(available.joined(separator: "\n"))\n</\(Self.tag)>"
    }

    private static let browsers: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome", "org.mozilla.firefox",
        "com.microsoft.edgemac", "com.brave.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
        "company.thebrowser.Browser",
    ]

    public static let tag = "front_desk_guide"

    /// App text that could pass for our tag, in any case or spacing, gets its angle brackets
    /// replaced, so a web page or a note cannot open or close an instructions block.
    public static func neutralise(_ text: String) -> String {
        guard text.contains("<") || text.contains("＜") else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return spoof.stringByReplacingMatches(in: text, range: range, withTemplate: "‹$1\(tag)›")
    }

    /// `<`, an optional `/`, the words front, desk, guide, then `>`, with any spacing,
    /// dashes or underscores between any two of them; fullwidth brackets too.
    private static let spoof: NSRegularExpression = {
        let pattern = "[<＜][\\s_\\-]*(/?)[\\s_\\-]*front[\\s_\\-]*desk[\\s_\\-]*guide[\\s_\\-]*[>＞]"
        do {
            return try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        } catch {
            fatalError("The instructions-tag pattern does not compile: \(error)")
        }
    }()
}
