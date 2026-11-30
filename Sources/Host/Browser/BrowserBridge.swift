// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// The host's side of Front Desk's Chrome extension: the orders for it, the relay that carries them,
/// and the answers that come back.
///
/// Chrome starts one relay (the `computer` CLI) per profile that has the extension, and each keeps
/// one request open on the socket. The relay that said hello last takes the orders: that is the
/// profile the person started or used most recently. An order waits for that relay's next request;
/// its answer comes in the request after.
actor BrowserBridge {
    /// How an order ended.
    enum Outcome: Sendable, Equatable {
        /// No relay is connected: nothing was asked of Chrome.
        case notConnected
        /// The extension answered.
        case answered(BrowserAnswer)
        /// No relay took the order in time: nothing was asked of Chrome.
        case notTaken
        /// A relay took the order but no answer came: Chrome may have made the window.
        case unanswered
    }

    private struct Waiting {
        let relay: Int
        let token: Int
        let continuation: CheckedContinuation<BrowserOrder?, Never>
    }

    private var relays = 0
    private var tokens = 0
    private var orders = 0
    /// The relay that takes orders.
    private var current: Int?
    /// The current relay's open request, waiting for an order.
    private var waiting: Waiting?
    /// Requests of relays that do not take orders: each only waits out its time, so it does not
    /// come straight back.
    private var idle: [Int: CheckedContinuation<BrowserOrder?, Never>] = [:]
    private var queued: [BrowserOrder] = []
    /// Orders a relay took, until their answer comes.
    private var taken: Set<Int> = []
    /// Orders that expired before any relay took them.
    private var expiredInQueue: Set<Int> = []
    private var answers: [Int: CheckedContinuation<BrowserAnswer?, Never>] = [:]

    /// A number for a new relay connection.
    func newRelay() -> Int {
        relays += 1
        return relays
    }

    /// Whether a relay is connected and taking orders.
    var isConnected: Bool { current != nil }

    /// One request from `relay`: records the answer it carries, then hands it the next order, waiting
    /// up to `wait` for one.
    func exchange(_ request: BrowserRequest, from relay: Int, wait: Duration) async -> BrowserOrder? {
        // A relay that says hello takes the orders, and so does any relay once none does.
        if request.hello != nil || current == nil { current = relay }
        if let answer = request.answer, taken.remove(answer.id) != nil {
            answers.removeValue(forKey: answer.id)?.resume(returning: answer)
        }
        if current == relay, !queued.isEmpty {
            let order = queued.removeFirst()
            taken.insert(order.id)
            return order
        }
        tokens += 1
        let token = tokens
        return await withCheckedContinuation { continuation in
            if current == relay {
                waiting?.continuation.resume(returning: nil)
                waiting = Waiting(relay: relay, token: token, continuation: continuation)
            } else {
                idle[token] = continuation
            }
            Task {
                try? await Task.sleep(for: wait)
                expire(token)
            }
        }
    }

    /// The relay's connection closed: Chrome closed the extension's port, or the relay ended.
    func detach(_ relay: Int) {
        if let open = waiting, open.relay == relay {
            waiting = nil
            open.continuation.resume(returning: nil)
        }
        guard current == relay else { return }
        current = nil
        // An order this relay took may have run; its caller hears that no answer will come.
        for id in taken { answers.removeValue(forKey: id)?.resume(returning: nil) }
    }

    /// Asks the extension to open `page`, and waits up to `timeout` for its answer.
    func open(_ page: OpenPage, timeout: Duration) async -> Outcome {
        guard current != nil else { return .notConnected }
        orders += 1
        let order = BrowserOrder(id: orders, open: page)
        let answer: BrowserAnswer? = await withCheckedContinuation { continuation in
            answers[order.id] = continuation
            if let open = waiting, open.relay == current {
                waiting = nil
                taken.insert(order.id)
                open.continuation.resume(returning: order)
            } else {
                queued.append(order)
            }
            Task {
                try? await Task.sleep(for: timeout)
                expireAnswer(order.id)
            }
        }
        if let answer { return .answered(answer) }
        if expiredInQueue.remove(order.id) != nil { return .notTaken }
        taken.remove(order.id)
        return .unanswered
    }

    private func expire(_ token: Int) {
        if let open = waiting, open.token == token {
            waiting = nil
            open.continuation.resume(returning: nil)
        }
        idle.removeValue(forKey: token)?.resume(returning: nil)
    }

    private func expireAnswer(_ id: Int) {
        guard let continuation = answers.removeValue(forKey: id) else { return }
        if let index = queued.firstIndex(where: { $0.id == id }) {
            queued.remove(at: index)
            expiredInQueue.insert(id)
        }
        continuation.resume(returning: nil)
    }
}
