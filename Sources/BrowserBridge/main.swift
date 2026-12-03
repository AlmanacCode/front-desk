// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
import Foundation
import Wire

/// Native Messaging bridge spawned by Chromium browsers (`com.usealmanac.frontdesk.browser`).
///
/// Chrome speaks 4-byte little-endian length-prefixed JSON on stdin/stdout; `Front Desk.app`
/// speaks newline-delimited JSON on `browser.sock`. This process connects the two, injecting the
/// discovered browser family and profile name so `Front Desk.app` knows every open profile.
enum BrowserBridgeMain {
    private static let maximumNativeFrameBytes = 16 * 1024 * 1024

    static func run() {
        signal(SIGPIPE, SIG_IGN)
        let identity = BrowserProfileDiscovery.detect()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = socketCandidates(home: home)

        var cachedHello: Data?
        var hostFD: Int32 = -1
        var hostLineBuffer = LineBuffer()

        while true {
            if hostFD < 0 {
                hostFD = connectToHost(candidates: candidates)
                if hostFD >= 0, let hello = cachedHello {
                    if !writeAll(fd: hostFD, data: hello) {
                        close(hostFD)
                        hostFD = -1
                    } else {
                        // Ask the extension for a fresh live hello (current tabs + file access)
                        // so a host restart never sits on stale cached tabs.
                        _ = writeNativeFrame(
                            fd: STDOUT_FILENO, payload: Data("{\"event\":\"bridge_reconnected\"}".utf8))
                    }
                }
            }

            var fds: [pollfd] = [pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)]
            if hostFD >= 0 {
                fds.append(pollfd(fd: hostFD, events: Int16(POLLIN), revents: 0))
            }

            let timeoutMs: Int32 = hostFD < 0 ? 500 : 2000
            let ready = fds.withUnsafeMutableBufferPointer { buf in
                poll(buf.baseAddress, nfds_t(buf.count), timeoutMs)
            }
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 { continue }

            // 1. Incoming frame from Chrome extension on stdin.
            if (fds[0].revents & Int16(POLLIN | POLLHUP | POLLERR)) != 0 {
                guard let frame = readNativeFrame(fd: STDIN_FILENO) else {
                    break
                }
                let line = wrapChromeFrame(frame, identity: identity)
                if isHelloFrame(frame) { cachedHello = line }
                if hostFD < 0 { hostFD = connectToHost(candidates: candidates) }
                if hostFD >= 0 {
                    if !writeAll(fd: hostFD, data: line) {
                        close(hostFD)
                        hostFD = -1
                    }
                }
            }

            // 2. Incoming command line from Front Desk.app on browser.sock.
            if fds.count > 1, (fds[1].revents & Int16(POLLIN | POLLHUP | POLLERR)) != 0 {
                var chunk = [UInt8](repeating: 0, count: 16_384)
                let count = read(hostFD, &chunk, chunk.count)
                if count <= 0 {
                    close(hostFD)
                    hostFD = -1
                    hostLineBuffer = LineBuffer()
                    continue
                }
                let data = Data(chunk.prefix(count))
                do {
                    for line in try hostLineBuffer.append(data) {
                        guard writeNativeFrame(fd: STDOUT_FILENO, payload: line) else { return }
                    }
                } catch {
                    close(hostFD)
                    hostFD = -1
                    hostLineBuffer = LineBuffer()
                }
            }
        }

        if hostFD >= 0 { close(hostFD) }
    }

    /// Orders candidate host sockets with the enclosing app bundle's own socket first, so a
    /// release `Front Desk.app` bridge never routes to a stale dev socket (or vice versa).
    private static func socketCandidates(home: URL) -> [URL] {
        var order: [String] = []
        if let own = enclosingBundleID() { order.append(own) }
        for fallback in ["com.usealmanac.computeruse", "com.usealmanac.computeruse.dev"] where !order.contains(fallback)
        {
            order.append(fallback)
        }
        return order.map { HostPaths(bundleID: $0, home: home).browserSocket }
    }

    private static func enclosingBundleID() -> String? {
        guard let executable = CommandLine.arguments.first, !executable.isEmpty else { return nil }
        // `<App>.app/Contents/Helpers/front-desk-browser-bridge` -> `<App>.app/Contents/Info.plist`
        let contents = URL(filePath: executable).resolvingSymlinksInPath()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let plist = contents.appending(path: "Info.plist")
        guard let dict = NSDictionary(contentsOf: plist),
            let bundleID = dict["CFBundleIdentifier"] as? String,
            !bundleID.isEmpty
        else { return nil }
        return bundleID
    }

    private static func connectToHost(candidates: [URL]) -> Int32 {
        for url in candidates {
            guard let address = UnixSocketAddress(url) else { continue }
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { continue }
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            let status = address.withSockaddr { connect(fd, $0, $1) }
            if status == 0 { return fd }
            close(fd)
        }
        return -1
    }

    private static func wrapChromeFrame(_ frame: Data, identity: BrowserProfileDiscovery.Identity) -> Data {
        do {
            let decoded = try WireCoding.decode(JSONValue.self, from: frame)
            guard case .object(var dict) = decoded else {
                var line = frame
                line.append(0x0A)
                return line
            }
            dict["browser"] = .string(identity.browser)
            dict["profile"] = .string(identity.profile)
            dict["profileDirectory"] = .string(identity.directory)
            return try WireCoding.encodeLine(JSONValue.object(dict))
        } catch {
            var line = frame
            line.append(0x0A)
            return line
        }
    }

    private static func isHelloFrame(_ frame: Data) -> Bool {
        do {
            let decoded = try WireCoding.decode(JSONValue.self, from: frame)
            guard case .object(let dict) = decoded,
                case .string(let event) = dict["event"]
            else { return false }
            return event == "hello"
        } catch {
            return false
        }
    }

    private static func readNativeFrame(fd: Int32) -> Data? {
        var header = [UInt8](repeating: 0, count: 4)
        guard readExact(fd: fd, into: &header, count: 4) else { return nil }
        let length =
            UInt32(header[0])
            | (UInt32(header[1]) << 8)
            | (UInt32(header[2]) << 16)
            | (UInt32(header[3]) << 24)
        guard length > 0, Int(length) <= maximumNativeFrameBytes else { return nil }
        var body = [UInt8](repeating: 0, count: Int(length))
        guard readExact(fd: fd, into: &body, count: Int(length)) else { return nil }
        return Data(body)
    }

    private static func writeNativeFrame(fd: Int32, payload: Data) -> Bool {
        guard payload.count <= maximumNativeFrameBytes else { return false }
        var length = UInt32(payload.count).littleEndian
        let header = withUnsafeBytes(of: &length) { Data($0) }
        return writeAll(fd: fd, data: header) && writeAll(fd: fd, data: payload)
    }

    private static func readExact(fd: Int32, into buffer: inout [UInt8], count: Int) -> Bool {
        var offset = 0
        while offset < count {
            let n = buffer.withUnsafeMutableBytes { ptr -> Int in
                guard let base = ptr.baseAddress else { return -1 }
                return read(fd, base.advanced(by: offset), count - offset)
            }
            if n < 0 {
                if errno == EINTR { continue }
                return false
            }
            if n == 0 { return false }
            offset += n
        }
        return true
    }

    private static func writeAll(fd: Int32, data: Data) -> Bool {
        var offset = 0
        let total = data.count
        while offset < total {
            let n = data.withUnsafeBytes { ptr -> Int in
                guard let base = ptr.baseAddress else { return -1 }
                return write(fd, base.advanced(by: offset), total - offset)
            }
            if n < 0 {
                if errno == EINTR { continue }
                return false
            }
            if n == 0 { return false }
            offset += n
        }
        return true
    }
}

BrowserBridgeMain.run()
