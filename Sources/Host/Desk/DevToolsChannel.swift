// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire

/// The agents' browser's developer-tools connection: one WebSocket to the browser target, commands
/// answered by ID. Only the few commands the desk needs: open a window where the desk wants it,
/// and close the browser.
actor DevToolsChannel {
    private let task: URLSessionWebSocketTask
    private var nextID = 1
    private var waiting: [Int: CheckedContinuation<JSONValue?, Never>] = [:]

    /// Connects to the browser's own WebSocket address, which the browser writes into its profile
    /// folder's `DevToolsActivePort` file as a port and a path.
    init(url: URL) {
        task = URLSession.shared.webSocketTask(with: url)
        task.resume()
        Task { await self.listen() }
    }

    /// Sends a command and returns its result, or nil when the browser answered with an error or
    /// not in time.
    func send(_ method: String, _ params: [String: JSONValue] = [:]) async -> JSONValue? {
        let id = nextID
        nextID += 1
        let message = JSONValue.object([
            "id": .number(Double(id)), "method": .string(method), "params": .object(params),
        ])
        do {
            let data = try JSONEncoder().encode(message)
            try await task.send(.string(String(decoding: data, as: UTF8.self)))
        } catch {
            Log.desk.error("The agents' browser did not take a command")
            return nil
        }
        Task {
            try await Task.sleep(for: DeskTiming.browserCommand)
            self.answer(id, with: nil)
        }
        return await withCheckedContinuation { waiting[id] = $0 }
    }

    func close() {
        task.cancel(with: .normalClosure, reason: nil)
        for continuation in waiting.values { continuation.resume(returning: nil) }
        waiting = [:]
    }

    private func listen() async {
        while true {
            let message: URLSessionWebSocketTask.Message
            do {
                message = try await task.receive()
            } catch {
                close()
                return
            }
            let data: Data
            switch message {
            case .string(let text): data = Data(text.utf8)
            case .data(let bytes): data = bytes
            @unknown default: continue
            }
            do {
                let decoded = try JSONDecoder().decode(JSONValue.self, from: data)
                guard case .number(let id)? = decoded["id"] else { continue }
                answer(Int(id), with: decoded["error"] == nil ? decoded["result"] ?? .null : nil)
            } catch {
                continue
            }
        }
    }

    private func answer(_ id: Int, with result: JSONValue?) {
        waiting.removeValue(forKey: id)?.resume(returning: result)
    }
}
