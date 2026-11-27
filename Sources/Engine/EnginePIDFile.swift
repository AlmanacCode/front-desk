// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Darwin
public import Foundation

/// Records the running child's pid and executable, so the next launch can end a child the last
/// host left behind. A child blocked in an accessibility call does not notice its parent's exit,
/// and a second child beside it would mean two generations driving the same apps.
public struct EnginePIDFile: Sendable {
    public let url: URL
    public let executable: URL

    public init(url: URL, executable: URL) {
        self.url = url
        self.executable = executable
    }

    func record(_ pids: [pid_t]) {
        do {
            try Data(pids.map { "\($0)\n" }.joined().utf8).write(to: url, options: .atomic)
        } catch {
            Log.engine.error("Could not record the engine pid: \(error, privacy: .public)")
        }
    }

    /// Kills each recorded process that is still our executable. SIGKILL at once: a leftover has
    /// no client and nothing to flush, and the check on its path keeps a reused pid safe.
    public func endLeftover() {
        defer { removeRecord() }
        guard let contents = FileManager.default.contents(atPath: url.path(percentEncoded: false)),
            let text = String(data: contents, encoding: .utf8)
        else { return }
        let ours = executable.resolvingSymlinksInPath().path(percentEncoded: false)
        for pid in text.split(separator: "\n").compactMap({ pid_t($0.trimmingCharacters(in: .whitespaces)) })
        where Self.executablePath(of: pid) == ours {
            Log.engine.notice("Ending a leftover engine process \(pid, privacy: .public)")
            kill(pid, SIGKILL)
        }
    }

    func removeRecord() {
        do {
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {
            return
        } catch {
            Log.engine.error("Could not remove the engine pid file: \(error, privacy: .public)")
        }
    }

    private static func executablePath(of pid: pid_t) -> String? {
        // PROC_PIDPATHINFO_MAXSIZE is four times MAXPATHLEN in <libproc.h>.
        var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
    }
}
