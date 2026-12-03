// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Darwin
import Foundation
import Wire

/// Unix socket listener for `front-desk-browser-bridge` processes (`browser.sock`, mode `0600`,
/// accepting only connections from the same user via `LOCAL_PEERCRED`).
final class BrowserSocket: Sendable {
    private let listener: Descriptor

    enum Failure: Error, CustomStringConvertible {
        case pathTooLong(String)
        case system(call: String, errno: Int32)

        var description: String {
            switch self {
            case .pathTooLong(let path): "browser socket path exceeds sun_path limit: \(path)"
            case .system(let call, let errno): "\(call) failed: \(String(cString: strerror(errno)))"
            }
        }
    }

    init(socketURL: URL) throws(Failure) {
        let path = socketURL.path(percentEncoded: false)
        guard path.utf8.count <= HostPaths.maximumSocketPathBytes, let address = UnixSocketAddress(socketURL) else {
            throw .pathTooLong(path)
        }
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw .system(call: "socket", errno: errno) }
        listener = Descriptor(fd)
        listener.closeOnExec()
        guard address.withSockaddr({ bind(fd, $0, $1) }) == 0 else {
            throw .system(call: "bind", errno: errno)
        }
        guard chmod(path, 0o600) == 0 else { throw .system(call: "chmod", errno: errno) }
        guard listen(fd, 16) == 0 else { throw .system(call: "listen", errno: errno) }
    }

    func acceptForever(onClient: @escaping @Sendable (Descriptor) -> Void) {
        let listener = listener
        let thread = Thread {
            while true {
                let accepted = accept(listener.rawValue, nil, nil)
                guard accepted >= 0 else {
                    if errno != EINTR && errno != ECONNABORTED {
                        Log.socket.error(
                            "browser accept failed: \(String(cString: strerror(errno)), privacy: .public)")
                    }
                    continue
                }
                let client = Descriptor(accepted)
                client.closeOnExec()
                var on: Int32 = 1
                setsockopt(accepted, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                guard Self.peerIsThisUser(client) else {
                    client.close()
                    continue
                }
                onClient(client)
            }
        }
        thread.name = "browser socket accept"
        thread.start()
    }

    private static func peerIsThisUser(_ client: Descriptor) -> Bool {
        var credentials = xucred()
        var length = socklen_t(MemoryLayout<xucred>.size)
        guard getsockopt(client.rawValue, SOL_LOCAL, LOCAL_PEERCRED, &credentials, &length) == 0,
            credentials.cr_version == XUCRED_VERSION
        else { return false }
        return credentials.cr_uid == geteuid()
    }
}
