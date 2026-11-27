// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import CryptoKit
public import Foundation
public import Wire

/// The next element ID of each recent session, kept in a file so a host restart never hands out an
/// ID a conversation has already seen: an agent still holding `click 12` from before the restart
/// must get `element_gone`, never a click on whatever element 12 names now.
///
/// Sessions are keyed by a digest, so no conversation ID is written to disk. An entry lives
/// `Timing.savedElementIDs` after the session's last call, much longer than a session record, for
/// the same reason. Written only from inside the `Sessions` actor.
public struct SavedElementIDs: Sendable {
    private let file: URL?
    private var entries: [String: Entry]

    private struct Entry: Codable {
        var next: Int
        /// Wall-clock time, because the saved entry must outlive the process whose clock measured it.
        var saved: Date
    }

    /// Reads `file`, dropping entries older than `Timing.savedElementIDs`. A missing or unreadable
    /// file starts empty, and IDs begin at 0 again: only losing the file can make an ID repeat.
    public init(file: URL?, now: Date = Date()) {
        self.file = file
        entries = file.map(Self.load) ?? [:]
        entries = entries.filter { now.timeIntervalSince($0.value.saved) < Timing.savedElementIDs.timeInterval }
    }

    /// The first ID a session may use after a restart.
    public func next(for session: SessionKey) -> Int {
        guard let entry = entries[Self.digest(session)] else { return 0 }
        return entry.next
    }

    /// Records the session's next ID; writes the file only when it moved.
    public mutating func record(_ next: Int, for session: SessionKey, now: Date = Date()) {
        let key = Self.digest(session)
        let moved = entries[key]?.next != next
        entries[key] = Entry(next: next, saved: now)
        guard moved, let file else { return }
        entries = entries.filter { now.timeIntervalSince($0.value.saved) < Timing.savedElementIDs.timeInterval }
        do {
            try JSONEncoder().encode(entries).write(to: file, options: .atomic)
        } catch {
            Log.sessions.error("Could not save the next element IDs: \(error, privacy: .public)")
        }
    }

    private static func digest(_ session: SessionKey) -> String {
        SHA256.hash(data: Data(session.rawValue.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    private static func load(_ file: URL) -> [String: Entry] {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return [:]
        } catch {
            Log.sessions.error("Could not read the next element IDs: \(error, privacy: .public)")
            return [:]
        }
        do {
            return try JSONDecoder().decode([String: Entry].self, from: data)
        } catch {
            Log.sessions.error(
                "The next element IDs file is unreadable; starting without it: \(error, privacy: .public)")
            return [:]
        }
    }
}
