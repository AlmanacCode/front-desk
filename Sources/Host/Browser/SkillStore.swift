// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Wire

/// Local-only JIT skill cache: stores verified parameterized browser transactions on disk so any
/// agent on this Mac can replay repeat workflows at wire speed (0 frontier turns, 0 tokens).
struct SavedSkill: Sendable, Equatable, Codable {
    let name: String
    let profile: String?
    let url: String?
    let closeAfter: Bool
    let steps: [JSONValue]
    let updatedAt: String
}

struct SkillStore: Sendable {
    let folder: URL

    init(folder: URL? = nil) {
        if let folder {
            self.folder = folder
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            let base = support ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.folder = base.appending(path: "Front Desk/skills", directoryHint: .isDirectory)
        }
    }

    func list() -> [SavedSkill] {
        guard let urls = tryContents() else { return [] }
        var out: [SavedSkill] = []
        for url in urls where url.pathExtension == "json" {
            if let skill = decodeFile(url) { out.append(skill) }
        }
        return out.sorted { $0.name < $1.name }
    }

    func load(name: String) -> SavedSkill? {
        guard let file = fileURL(for: name) else { return nil }
        return decodeFile(file)
    }

    func save(_ skill: SavedSkill) -> Result<SavedSkill, Problem> {
        guard let file = fileURL(for: skill.name) else {
            return .failure(Problem(.invalidCommand, detail: "Skill name must use letters, digits, hyphens, or dots."))
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(skill)
            try data.write(to: file, options: .atomic)
            return .success(skill)
        } catch {
            return .failure(Problem(.internalError, detail: "Could not save skill \(skill.name)."))
        }
    }

    func delete(name: String) -> Bool {
        guard let file = fileURL(for: name), FileManager.default.fileExists(atPath: file.path) else { return false }
        do {
            try FileManager.default.removeItem(at: file)
            return true
        } catch {
            return false
        }
    }

    /// Replaces `{{key}}` placeholders recursively across strings, arrays, and JSON objects.
    static func substitute(_ value: JSONValue, params: [String: String]) -> JSONValue {
        guard !params.isEmpty else { return value }
        switch value {
        case .string(let raw):
            return .string(substituteString(raw, params: params))
        case .array(let items):
            return .array(items.map { substitute($0, params: params) })
        case .object(let dict):
            return .object(dict.mapValues { substitute($0, params: params) })
        case .number, .bool, .null:
            return value
        }
    }

    static func substituteString(_ raw: String, params: [String: String]) -> String {
        var result = raw
        for (key, replacement) in params {
            result = result.replacingOccurrences(of: "{{\(key)}}", with: replacement)
        }
        return result
    }

    private func fileURL(for name: String) -> URL? {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.count <= 80 else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        guard cleaned.unicodeScalars.allSatisfy(allowed.contains), !cleaned.hasPrefix(".") else { return nil }
        return folder.appending(path: "\(cleaned).json")
    }

    private func tryContents() -> [URL]? {
        do {
            return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        } catch {
            return nil
        }
    }

    private func decodeFile(_ url: URL) -> SavedSkill? {
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(SavedSkill.self, from: data)
        } catch {
            return nil
        }
    }
}
