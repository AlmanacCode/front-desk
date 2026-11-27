// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation

/// Homebrew owns its link. Setup owns only a local link it has recorded creating.
struct CommandLink {
    var home = FileManager.default.homeDirectoryForCurrentUser
    var brewBins = [URL(filePath: "/opt/homebrew/bin"), URL(filePath: "/usr/local/bin")]

    var local: URL { home.appending(path: ".local/bin/computer") }
    private var brew: [URL] { brewBins.map { $0.appending(path: "computer") } }

    var knownTargets: [URL] {
        (brew + [local]).compactMap { link in
            guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)
            else { return nil }
            return URL(filePath: destination, relativeTo: link.deletingLastPathComponent()).resolvingSymlinksInPath()
        }
    }

    func install(target: URL, written: inout Set<String>) throws -> URL? {
        let files = FileManager.default
        let target = target.resolvingSymlinksInPath()
        if let brew = brew.first(where: { $0.resolvingSymlinksInPath() == target }) {
            if written.contains(local.path), local.resolvingSymlinksInPath() == target {
                try files.removeItem(at: local)
                written.remove(local.path)
            }
            return brew
        }
        let existing = try? files.destinationOfSymbolicLink(atPath: local.path)
        if local.resolvingSymlinksInPath() == target { return local }
        if let existing, written.contains(local.path),
            existing.hasSuffix(".app/Contents/Helpers/computer"),
            target.path.hasSuffix(".app/Contents/Helpers/computer")
        {
            let staged = local.deletingLastPathComponent().appending(path: ".computer-" + UUID().uuidString)
            try files.createSymbolicLink(at: staged, withDestinationURL: target)
            do {
                _ = try files.replaceItemAt(local, withItemAt: staged)
            } catch {
                try files.removeItem(at: staged)
                throw error
            }
            return local
        }
        guard existing == nil, !files.fileExists(atPath: local.path) else { return nil }
        try files.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.createSymbolicLink(at: local, withDestinationURL: target)
        written.insert(local.path)
        return local
    }
}
