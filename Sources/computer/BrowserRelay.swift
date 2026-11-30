// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
import Foundation
import Wire

/// Front Desk's end of its Chrome extension's native messaging. Chrome starts this program with the
/// extension's origin as its one argument and talks to it over stdin and stdout: each message is a
/// 32-bit length in the Mac's byte order, then that much JSON. The relay carries the extension's
/// hello and answers to the host and the host's orders back, unchanged. It decides nothing and
/// never starts Front Desk: while Front Desk is not running it waits, and it ends when Chrome
/// closes the connection.
enum BrowserRelay {
    static func run(origin: String) -> Int32 {
        guard origin == ChromeExtension.origin, let app = AppInstall.enclosingThisExecutable(),
            let address = UnixSocketAddress(HostPaths(bundleID: app.bundleID).socket)
        else { return 1 }
        guard let hello: BrowserHello = read(BrowserHello.self, waiting: nil) else { return 0 }
        var answer: BrowserAnswer?
        while true {
            guard let connection = connect(address, app: app) else {
                // Front Desk is not running: wait, unless Chrome closed the connection meanwhile.
                guard chromeStays(for: Timing.browserReconnect) else { return 0 }
                continue
            }
            exchange(hello, answer: &answer, over: connection)
            // Front Desk quit, restarted or refused the request: wait before saying hello again, so
            // a host that keeps refusing is not asked over and over.
            guard chromeStays(for: Timing.browserReconnect) else { return 0 }
        }
    }

    /// Carries orders and answers over one connection until it breaks. Ends the process when Chrome
    /// closes its side.
    private static func exchange(_ hello: BrowserHello, answer: inout BrowserAnswer?, over connection: HostConnection) {
        var greeting: BrowserHello? = hello
        while true {
            let request = Request.browser(BrowserRequest(hello: greeting, answer: answer))
            let reply = connection.call(
                request, expecting: BrowserReply.self, deadline: Deadline(fromNow: Timing.browserRequest))
            guard case .success(let next) = reply else { return }
            greeting = nil
            answer = nil
            guard let order = next.order else { continue }
            guard write(order) else { exit(0) }
            // No answer in time leaves the host's order unanswered; Chrome gone ends the relay.
            guard let reply = read(BrowserAnswer.self, waiting: Timing.browserAnswer) else {
                guard chromeStays(for: .zero) else { exit(0) }
                continue
            }
            answer = reply
        }
    }

    private static func connect(_ address: UnixSocketAddress, app: AppInstall) -> HostConnection? {
        guard case .connected(let connection) = HostConnection.open(address) else { return nil }
        let hello = Hello(
            client: Software(name: "computer", version: ProductVersion.current),
            bundlePath: app.bundle.resolvingSymlinksInPath().path)
        let greeted = connection.call(
            .hello(hello), expecting: HelloReply.self, deadline: Deadline(fromNow: Timing.browserHello))
        guard case .success = greeted else { return nil }
        return connection
    }

    /// Whether Chrome still holds the connection after `duration`: stdin stays open and silent.
    private static func chromeStays(for duration: Duration) -> Bool {
        var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        let milliseconds = Int32(duration.components.seconds * 1000)
        let ready = poll(&descriptor, 1, milliseconds)
        return ready == 0
    }

    /// One message from Chrome, waiting at most `waiting` (forever when nil). Nil at the end of the
    /// connection, after the wait, or for a message that is not the expected JSON.
    private static func read<Message: Decodable>(_ type: Message.Type, waiting: Duration?) -> Message? {
        if let waiting {
            var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            let milliseconds = Int32(waiting.components.seconds * 1000)
            guard poll(&descriptor, 1, milliseconds) == 1 else { return nil }
        }
        guard let header = readExactly(4) else { return nil }
        let length = header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        guard length <= Self.largestMessage, let body = readExactly(Int(length)) else { return nil }
        do {
            return try JSONDecoder().decode(Message.self, from: body)
        } catch {
            return nil
        }
    }

    private static func write(_ order: BrowserOrder) -> Bool {
        let body: Data
        do {
            body = try JSONEncoder().encode(order)
        } catch {
            return false
        }
        let header = withUnsafeBytes(of: UInt32(body.count)) { Data($0) }
        return Descriptor(STDOUT_FILENO).writeAll(header + body)
    }

    private static func readExactly(_ count: Int) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: max(count, 1))
        while data.count < count {
            let got = Darwin.read(STDIN_FILENO, &buffer, count - data.count)
            if got < 0 && errno == EINTR { continue }
            guard got > 0 else { return nil }
            data.append(contentsOf: buffer[0..<got])
        }
        return data
    }

    /// Chrome's own limit for a message to a native messaging host is 4 GB; the extension's
    /// answers are a few hundred bytes.
    private static let largestMessage: UInt32 = 1 << 20
}
