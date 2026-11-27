// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation

/// The files and folders Front Desk created outside its own folders, one path per entry, so
/// removing it can undo every one. Kept in the app's support folder as a sorted JSON list.
struct WrittenFiles: Sendable {
    let file: URL

    func load() -> Set<String> {
        do {
            return Set(try JSONDecoder().decode([String].self, from: Data(contentsOf: file)))
        } catch CocoaError.fileReadNoSuchFile {
            return []
        } catch {
            Log.setup.error("The record of written files is unreadable; starting a new one: \(error, privacy: .public)")
            return []
        }
    }

    func save(_ paths: Set<String>) {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            try encoder.encode(paths.sorted()).write(to: file, options: .atomic)
        } catch {
            Log.setup.error("Could not save the record of written files: \(error, privacy: .public)")
        }
    }
}
