// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Darwin
import Foundation
import Wire

/// The host's listening socket: `host.sock` in the host's `0700` support folder, itself `0600`,
/// accepting only processes of the same user. Accepted connections are handed to `serve`.
final class HostSocket: Sendable {
    private let listener: Descriptor

    enum Failure: Error, CustomStringConvertible {
        case pathTooLong(String)
        case system(call: String, errno: Int32)

        var description: String {
            switch self {
            case .pathTooLong(let path): "socket path is over the sun_path limit: \(path)"
            case .system(let call, let errno): "\(call) failed: \(String(cString: strerror(errno)))"
            }
        }
    }

    /// Binds and listens. The caller holds `SingleInstance`, so any socket file left at the path
    /// belongs to a host that has exited and is removed first.
    init(paths: HostPaths) throws(Failure) {
        let path = paths.socket.path(percentEncoded: false)
        guard paths.socketPathFits, let address = UnixSocketAddress(paths.socket) else {
            throw .pathTooLong(path)
        }
        unlink(path)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw .system(call: "socket", errno: errno) }
        listener = Descriptor(descriptor)
        listener.closeOnExec()
        let bound = address.withSockaddr { bind(descriptor, $0, $1) }
        guard bound == 0 else { throw .system(call: "bind", errno: errno) }
        guard chmod(path, 0o600) == 0 else { throw .system(call: "chmod", errno: errno) }
        // 16: clients are short-lived CLI calls; a burst from parallel agents fits.
        guard listen(descriptor, 16) == 0 else { throw .system(call: "listen", errno: errno) }
    }

    /// Accepts connections on a thread of its own for the life of the process. Each accepted
    /// client from this user is passed to `serve`; any other user's is closed at once.
    func acceptForever(serve: @escaping @Sendable (Descriptor) -> Void) {
        let listener = listener
        let thread = Thread {
            while true {
                let accepted = accept(listener.rawValue, nil, nil)
                guard accepted >= 0 else {
                    if errno != EINTR && errno != ECONNABORTED {
                        Log.socket.error("accept failed: \(String(cString: strerror(errno)), privacy: .public)")
                    }
                    continue
                }
                let client = Descriptor(accepted)
                client.closeOnExec()
                var on: Int32 = 1
                setsockopt(accepted, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                guard Self.peerIsThisUser(client) else {
                    Log.socket.error("Refused a connection from another user")
                    client.close()
                    continue
                }
                serve(client)
            }
        }
        thread.name = "host socket accept"
        thread.start()
    }

    /// `LOCAL_PEERCRED` names the connecting process's effective uid; the socket's file mode
    /// already keeps other users out, and this check does not rely on it.
    private static func peerIsThisUser(_ client: Descriptor) -> Bool {
        var credentials = xucred()
        var length = socklen_t(MemoryLayout<xucred>.size)
        guard getsockopt(client.rawValue, SOL_LOCAL, LOCAL_PEERCRED, &credentials, &length) == 0,
            credentials.cr_version == XUCRED_VERSION
        else { return false }
        return credentials.cr_uid == geteuid()
    }
}
