// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation

/// The sessions' screenshots and saved trees. All of it goes at launch; a session's folder goes
/// once nothing has been written to it for as long as a session record lives.
enum SessionCaches {
    static func removeAll(_ root: URL) {
        guard FileManager.default.fileExists(atPath: root.path(percentEncoded: false)) else { return }
        do {
            try FileManager.default.removeItem(at: root)
        } catch {
            Log.sessions.error("Could not clear the session caches: \(error, privacy: .public)")
        }
    }

    /// The names of the session folders that hold `file`.
    static func marked(_ root: URL, file: String) -> Set<String> {
        let folders: [URL]
        do {
            folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        } catch {
            Log.sessions.error("Could not list the session caches: \(error, privacy: .public)")
            return []
        }
        let marked = folders.filter {
            FileManager.default.fileExists(atPath: $0.appending(path: file).path(percentEncoded: false))
        }
        return Set(marked.map(\.lastPathComponent))
    }

    static func prune(_ root: URL, now: Date = Date()) {
        let folders: [URL]
        do {
            folders = try FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.contentModificationDateKey])
        } catch CocoaError.fileReadNoSuchFile {
            return
        } catch {
            Log.sessions.error("Could not list the session caches: \(error, privacy: .public)")
            return
        }
        for folder in folders {
            do {
                let modified = try folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                guard let modified, now.timeIntervalSince(modified) > Timing.sessionRecord.timeInterval else {
                    continue
                }
                try FileManager.default.removeItem(at: folder)
            } catch {
                Log.sessions.error("Could not remove an old session cache: \(error, privacy: .public)")
            }
        }
    }
}
