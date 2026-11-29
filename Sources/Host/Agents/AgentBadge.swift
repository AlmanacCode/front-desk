// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Security
import SwiftUI

/// The icon that stands for an agent wherever it is named, in this order: its own app's icon, read
/// from the app installed on this Mac (an agent that runs in a terminal, such as Claude Code, wears
/// its maker's desktop app, found by the same signing table that names it); else its brand mark
/// from Simple Icons, printed on a small paper tile; else nothing, and it keeps its coloured dot.
/// Found once per agent and kept.
@MainActor
enum AgentIcons {
    private static var found: [String: NSImage] = [:]
    private static var absent: Set<String> = []

    /// Agents that run in a terminal, and the desktop app of the same maker whose icon they wear.
    /// Codex and Antigravity share their app's name, so they need no line here.
    private static let makersApp = ["Claude Code": "Claude"]

    /// Brand marks bundled from Simple Icons (CC0), by agent: the file's name and the brand's
    /// colour. Brands Simple Icons does not carry (OpenAI, Antigravity, T3 Code) keep the dot.
    private static let marks: [String: (file: String, colour: UInt32)] = [
        "Claude Code": ("claudecode", 0xD97757),
        "Claude": ("claude", 0xD97757),
        "Gemini": ("googlegemini", 0x8E75B2),
        "Cursor": ("cursor", 0x000000),
        "Ghostty": ("ghostty", 0x3551F3),
    ]

    /// Where the marks are: inside the app. Tests point it at the source tree.
    static var marksFolder = Bundle.main.bundleURL.appending(path: "Contents/Resources/agent-marks") {
        didSet { absent.removeAll() }
    }

    static func icon(for agent: String) -> NSImage? {
        if let icon = found[agent] { return icon }
        if absent.contains(agent) { return nil }
        let icon = locate(agent)
        if let icon { found[agent] = icon } else { absent.insert(agent) }
        return icon
    }

    /// A copy sized for a menu row; the icon keeps every representation, so it stays sharp.
    static func menuImage(for agent: String) -> NSImage? {
        guard let icon = icon(for: agent)?.copy() as? NSImage else { return nil }
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }

    /// The signed bundle gives both presence surfaces the same mark for the stable session name.
    static func presenceMark(for nameTag: String) -> NSImage? {
        guard let folder = Bundle.main.resourceURL?.appending(path: "presence-marks") else { return nil }
        if let separator = nameTag.lastIndex(of: " ") {
            let name = nameTag.prefix(upTo: separator)
            if !name.isEmpty, !name.contains("/"),
                let mark = NSImage(contentsOf: folder.appending(path: "\(name).png"))
            {
                return mark
            }
        }
        return NSImage(contentsOf: folder.appending(path: "Unknown.png"))
    }

    private static func locate(_ agent: String) -> NSImage? {
        if agent == KnownAgent.practice?.name { return NSApplication.shared.applicationIconImage }
        let appName = makersApp[agent] ?? agent
        for app in KnownAgent.all where app.kind == .app && app.name == appName {
            for url in NSWorkspace.shared.urlsForApplications(withBundleIdentifier: app.identifier)
            where signed(url, by: app.team) {
                return NSWorkspace.shared.icon(forFile: url.path(percentEncoded: false))
            }
        }
        return mark(agent)
    }

    /// The brand mark on a paper tile, the shape of an app icon, so a black mark (Cursor's) reads
    /// on an ink tag as well as on paper. Drawn at whatever size it is shown, so it stays sharp.
    private static func mark(_ agent: String) -> NSImage? {
        guard let mark = marks[agent],
            let glyph = NSImage(contentsOf: marksFolder.appending(path: "\(mark.file).svg"))
        else { return nil }
        let colour = NSColor(hex: mark.colour)
        return NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            let tile = NSBezierPath(
                roundedRect: rect.insetBy(dx: rect.width * 0.06, dy: rect.height * 0.06),
                xRadius: rect.width * 0.22, yRadius: rect.height * 0.22)
            NSColor(hex: 0xFBFAF7).setFill()
            tile.fill()
            NSColor.black.withAlphaComponent(0.12).setStroke()
            tile.lineWidth = rect.width / 32
            tile.stroke()
            let inner = rect.insetBy(dx: rect.width * 0.24, dy: rect.height * 0.24)
            let tinted = NSImage(size: inner.size, flipped: false) { box in
                glyph.draw(in: box)
                colour.setFill()
                box.fill(using: .sourceIn)
                return true
            }
            tinted.draw(in: inner)
            return true
        }
    }

    /// Whether the app at `url` is signed by `team`; for Apple's own apps (no team), whether it
    /// is one of the system's.
    private static func signed(_ url: URL, by team: String?) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return false }
        var details: CFDictionary?
        guard
            SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &details)
                == errSecSuccess
        else { return false }
        let signer = (details as NSDictionary?)?[kSecCodeInfoTeamIdentifier] as? String
        guard let team else { return signer == nil && url.path(percentEncoded: false).hasPrefix("/System/") }
        return signer == team
    }
}

/// The agent's mark: its app icon, or its hue dot when the app is not on this Mac.
struct AgentMark: View {
    let name: String
    var size: CGFloat = 16

    var body: some View {
        if let icon = AgentIcons.icon(for: name) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            Circle().fill(AgentHue.of(name)).frame(width: size * 0.5, height: size * 0.5)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

/// An agent named the one way everywhere: its mark, then its name.
struct AgentBadge: View {
    let name: String
    var size: CGFloat = 16
    var font: Font = Ink.body

    var body: some View {
        HStack(spacing: size * 0.45) {
            AgentMark(name: name, size: size)
            Text(name).font(font)
        }
    }
}
