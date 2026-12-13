// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Darwin
import Foundation
import Security
import Wire

/// Reads a client's ancestry from the kernel and checks each process's code signature.
enum ProcessAncestry {
    /// The process on the other end of `client`: its ancestry, and the app macOS holds responsible
    /// for it, each checked against its code signature. Nil only when the kernel will not say who
    /// connected.
    static func caller(behind client: Descriptor) -> Caller? {
        var pid: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(client.rawValue, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0 else { return nil }
        let chain = chain(from: pid)
        let responsible = responsibleProcess(pid).flatMap { $0 == pid ? nil : read($0)?.ancestor }
        return Caller(chain: chain, responsible: responsible)
    }

    struct Caller {
        /// The client and its parents, nearest first.
        let chain: [AgentIdentity.Ancestor]
        /// The app macOS holds responsible for the client, when that is another process.
        let responsible: AgentIdentity.Ancestor?
    }

    /// The process macOS holds responsible for `pid`: the app that started it, directly or through
    /// shells and agents, for as long as it runs, even after its parent exits; an app for the panel
    /// and view services it started (a sandboxed app's Save panel runs in a service of its own).
    static func responsibleProcess(_ pid: Int32) -> Int32? {
        guard let responsible else { return nil }
        let owner = responsible(pid)
        return owner > 0 ? owner : nil
    }

    private typealias Responsible = @convention(c) (pid_t) -> pid_t

    private static let responsible: Responsible? = dlsym(
        UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid"
    ).map { unsafeBitCast($0, to: Responsible.self) }

    /// `pid` and its parents, nearest first, up to but not including launchd. 32 bounds a walk that
    /// cannot loop in practice, since parent links only point to older processes.
    static func chain(from pid: pid_t) -> [AgentIdentity.Ancestor] {
        var chain: [AgentIdentity.Ancestor] = []
        var next = pid
        while next > 1, chain.count < 32, let found = read(next) {
            chain.append(found.ancestor)
            next = found.parent
        }
        return chain
    }

    private static func read(_ pid: pid_t) -> (ancestor: AgentIdentity.Ancestor, parent: pid_t)? {
        guard let before = bsdInfo(pid) else { return nil }
        let process = ProcessIdentity(
            pid: pid, startMicroseconds: Int64(before.pbi_start_tvsec) * 1_000_000 + Int64(before.pbi_start_tvusec))
        let known = verifiedProgram(pid)
        // The pid could have been reused while the signature was read; a different start time
        // means the signature belongs to another process, so this one is not known.
        guard let after = bsdInfo(pid), after.pbi_start_tvsec == before.pbi_start_tvsec,
            after.pbi_start_tvusec == before.pbi_start_tvusec
        else { return nil }
        let ancestor = AgentIdentity.Ancestor(process: process, executableName: executableName(pid), known: known)
        return (ancestor, pid_t(before.pbi_ppid))
    }

    /// Whether the process still runs: the same pid with the same start time.
    static func isAlive(_ process: ProcessIdentity) -> Bool {
        matchesIdentity(process) == true
    }

    private static func matchesIdentity(_ process: ProcessIdentity) -> Bool? {
        guard let info = bsdInfo(process.pid) else { return nil }
        return Int64(info.pbi_start_tvsec) * 1_000_000 + Int64(info.pbi_start_tvusec) == process.startMicroseconds
    }

    /// A failed process read is not proof that a window is free. Keep the hold on
    /// ambiguous errors. Caller verification still needs a positive identity match.
    static func mayStillBeRunning(_ process: ProcessIdentity) -> Bool {
        if let matches = matchesIdentity(process) { return matches }
        return process.pid > 0 && (kill(process.pid, 0) == 0 || errno != ESRCH)
    }

    /// Whether any process has this pid now: an app's, for a session holding it.
    static func isRunning(_ pid: pid_t) -> Bool {
        pid > 0 && bsdInfo(pid) != nil
    }

    /// The immediate parent pid of `pid`, if the process is running.
    static func parentProcess(_ pid: Int32) -> Int32? {
        guard pid > 0, let info = bsdInfo(pid) else { return nil }
        return Int32(info.pbi_ppid)
    }

    private static func bsdInfo(_ pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info
    }

    private static func executableName(_ pid: pid_t) -> String {
        // PROC_PIDPATHINFO_MAXSIZE is four times MAXPATHLEN in <libproc.h>.
        var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return "pid \(pid)" }
        return URL(filePath: String(decoding: buffer.prefix(Int(length)), as: UTF8.self)).lastPathComponent
    }

    /// The known program `pid` is, if its running code is validly signed as one. Only a process
    /// whose signing details name a known program pays for the full validity check.
    private static func verifiedProgram(_ pid: pid_t) -> KnownAgent? {
        var code: SecCode?
        let attributes = [kSecGuestAttributePid: pid] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var details: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &details) == errSecSuccess,
            let details = details as NSDictionary?,
            let identifier = details[kSecCodeInfoIdentifier] as? String
        else { return nil }
        let team = details[kSecCodeInfoTeamIdentifier] as? String
        guard let known = KnownAgent.matching(team: team, identifier: identifier) else { return nil }
        var requirement: SecRequirement?
        guard
            SecRequirementCreateWithString(known.requirement(forIdentifier: identifier) as CFString, [], &requirement)
                == errSecSuccess,
            SecCodeCheckValidity(code, [], requirement) == errSecSuccess
        else { return nil }
        return known
    }
}
