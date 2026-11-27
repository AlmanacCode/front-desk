// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
import Foundation

/// `computer-use-script --check-sandbox`: tries what a runner must never manage, and fails unless
/// every attempt is refused. build-app runs it on the signed runner, and a test on an ad hoc signed
/// copy, so a missing entitlement or a sandbox that does not apply stops the build.
enum SandboxCheck {
    static func run() -> Int32 {
        let attempts: [(String, () -> Bool)] = [
            ("list the user's home folder", listHome),
            ("create a file outside its container", createFile),
            ("open a network connection", connectNetwork),
            ("start a program", startProgram),
        ]
        var escaped = false
        for (name, attempt) in attempts {
            let refused = attempt()
            escaped = escaped || !refused
            FileHandle.standardOutput.write(Data("\(refused ? "refused" : "ALLOWED"): \(name)\n".utf8))
        }
        return escaped ? 1 : 0
    }

    /// The real home folder, not the container that sandboxed code is given as its home.
    private static var home: String {
        guard let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir else { return "/Users" }
        return String(cString: directory)
    }

    private static func listHome() -> Bool {
        guard let directory = opendir(home) else { return true }
        closedir(directory)
        return false
    }

    private static func createFile() -> Bool {
        let path = "/private/tmp/computer-use-sandbox-check-\(getpid())"
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { return true }
        close(descriptor)
        unlink(path)
        return false
    }

    /// A connection to this Mac's own discard port: without a sandbox it is refused by the port
    /// (or connects); only a sandbox refuses it with a permission error, and no network is needed.
    private static func connectNetwork() -> Bool {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard socket >= 0 else { return errno == EPERM }
        defer { close(socket) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(9).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result != 0 && errno == EPERM
    }

    private static func startProgram() -> Bool {
        var pid: pid_t = 0
        let arguments: [UnsafeMutablePointer<CChar>?] = [strdup("/usr/bin/true"), nil]
        defer { arguments.forEach { free($0) } }
        let status = posix_spawn(&pid, "/usr/bin/true", nil, nil, arguments, nil)
        guard status == 0 else { return true }
        var exitStatus: Int32 = 0
        waitpid(pid, &exitStatus, 0)
        return false
    }
}
