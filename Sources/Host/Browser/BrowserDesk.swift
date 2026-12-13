// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import CoreGraphics
import Foundation
import ImageIO
import Wire

enum BrowserCallContext {
    @TaskLocal static var deadline: Deadline?

    /// Milliseconds left for the extension to finish and reply cleanly before the host deadline.
    static var remainingBudgetMs: Int? {
        guard let deadline else { return nil }
        let rawMs = Int((deadline.remaining.timeInterval * 1000).rounded(.down))
        return max(1, rawMs - min(500, rawMs / 10))
    }
}

/// Live frame emitted by a background browser tab's screencast for `BrowserLiveTile`.
struct BrowserLiveFrame: Sendable {
    let session: SessionKey
    let nameTag: String
    let profileID: String
    let tabID: Int
    let title: String
    let image: CGImage
}

/// One element returned by the extension's hybrid CDP AX + DOM snapshot, mapped to a never-repeating
/// Front Desk `ElementID` for diffing and actions.
struct BrowserElement: Sendable, Equatable {
    let id: ElementID
    let backendNodeID: Int
    let role: String
    let title: String
    let value: String
    let description: String
    let editable: Bool
    let states: [String]
    let depth: Int

    var line: String {
        let indent = String(repeating: "  ", count: min(depth, 10))
        var parts: [String] = ["\(indent)\(id.rawValue) \(role)"]
        if !title.isEmpty { parts.append("\"\(title)\"") }
        if !value.isEmpty && value != title { parts.append("value=\"\(value)\"") }
        if editable { parts.append("[editable]") }
        if !states.isEmpty { parts.append("[\(states.joined(separator: ","))]") }
        return parts.joined(separator: " ")
    }

    /// Structured representation matching desktop `element(...)` in `computer js`.
    var jsonValue: JSONValue {
        .object([
            "id": .number(Double(id.rawValue)),
            "role": .string(role),
            "title": .string(title),
            "description": .string(description),
            "value": .string(value),
            "placeholder": .null,
            "help": .null,
            "identifier": .null,
            "settable": .bool(editable),
            "states": .array(states.map(JSONValue.string)),
            "actions": .array([]),
            "parent": .null,
            "depth": .number(Double(depth)),
            "line": .string(line),
        ])
    }
}

/// The host's single authority over connected browser profiles and tabs.
///
/// Routes browser commands from `computer` (and `computer js`), enforces `StopSwitch` and
/// `ProtectedDomains`, keeps never-repeating element IDs and state diffs per session, and detaches
/// every browser debugger immediately when Stop fires.
actor BrowserDesk {
    final class ProfileLink {
        let key: String
        let descriptor: Descriptor
        var browser: String = "Chrome"
        var profile: String = "Default"
        var instanceID: String?
        var fileAccessAllowed = false
        var verifiedUploads = false
        var uploadReceipts = false
        var downloads: [SessionKey: [BrowserDownload]] = [:]
        var tabs: [BrowserTabInfo] = []

        var slug: String {
            "\(browser.lowercased()):\(instanceID ?? key)"
        }

        init(key: String, descriptor: Descriptor) {
            self.key = key
            self.descriptor = descriptor
        }
    }

    struct SessionTabState {
        var profileID: String
        var tabID: Int
        var title: String
        var url: String
        var nameTag: String
        var lastElements: [BrowserElement] = []
        var shown = false
        var backendByElement: [ElementID: Int] = [:]
        var elementByBackend: [Int: ElementID] = [:]
        var userActed = false
    }

    struct PendingRPC {
        let method: String
        let profileKey: String
        let continuation: CheckedContinuation<Result<JSONValue, Problem>, Never>
        var timeout: Task<Void, Never>?
    }

    let stops: StopSwitch
    let protection: ProtectedDomains
    let caches: URL
    let skills: SkillStore
    var onLiveFrame: @Sendable (BrowserLiveFrame) -> Void
    var onLiveEnded: @Sendable (SessionKey) -> Void
    var links: [String: ProfileLink] = [:]
    var pending: [Int: PendingRPC] = [:]
    var nextRequestID = 1
    var nextElementID = 100_000
    var sessionTabs: [SessionKey: SessionTabState] = [:]

    init(
        stops: StopSwitch,
        protection: ProtectedDomains = ProtectedDomains(),
        caches: URL,
        skills: SkillStore = SkillStore(),
        onLiveFrame: @escaping @Sendable (BrowserLiveFrame) -> Void = { _ in },
        onLiveEnded: @escaping @Sendable (SessionKey) -> Void = { _ in }
    ) {
        self.stops = stops
        self.protection = protection
        self.caches = caches
        self.skills = skills
        self.onLiveFrame = onLiveFrame
        self.onLiveEnded = onLiveEnded
    }

    func setLiveHandlers(
        onFrame: @escaping @Sendable (BrowserLiveFrame) -> Void,
        onEnded: @escaping @Sendable (SessionKey) -> Void
    ) {
        onLiveFrame = onFrame
        onLiveEnded = onEnded
    }

    /// Serves one accepted connection from `front-desk-browser-bridge`.
    func serve(_ client: Descriptor) async {
        let key = UUID().uuidString
        let link = ProfileLink(key: key, descriptor: client)
        links[key] = link

        var lines = LineBuffer()
        for await chunk in client.chunks(threadName: "browser bridge \(client.rawValue)") {
            do {
                for line in try lines.append(chunk) {
                    handleIncomingLine(line, from: key)
                }
            } catch {
                break
            }
        }
        // A reconnected profile gets a new key. Its old trees and players cannot be reused.
        for (session, state) in sessionTabs where state.profileID == key {
            sessionTabs.removeValue(forKey: session)
            onLiveEnded(session)
        }
        links.removeValue(forKey: key)
        failPendingRPCs(forProfile: key)
        client.close()
    }

    /// Snapshot of all connected browser profiles for `computer browsers` and `computer doctor`.
    func connectedProfiles() -> [BrowserProfileInfo] {
        links.values.filter { $0.instanceID != nil }.map { link in
            BrowserProfileInfo(
                id: link.key,
                browser: link.browser,
                profile: link.profile,
                fileAccessAllowed: link.fileAccessAllowed,
                verifiedUploads: link.verifiedUploads,
                tabCount: link.tabs.count,
                attachedCount: link.tabs.filter(\.attached).count)
        }.sorted { ($0.browser, $0.profile) < ($1.browser, $1.profile) }
    }

    /// Immediately detaches `chrome.debugger` on every connected browser profile (called on Stop).
    func detachAll() async {
        let sessions = Array(sessionTabs.keys)
        sessionTabs.removeAll()
        for link in links.values { link.downloads.removeAll() }
        for session in sessions { onLiveEnded(session) }
        for key in links.keys {
            _ = await sendRPC(to: key, method: "tab.detachAll", params: .object([:]))
        }
    }

    /// Releases and detaches the tab held by one session (called on per-session Stop or `computer end`).
    func release(session: SessionKey) async {
        for link in links.values { link.downloads.removeValue(forKey: session) }
        guard let held = sessionTabs.removeValue(forKey: session) else { return }
        onLiveEnded(session)
        guard !sessionTabs.values.contains(where: { $0.profileID == held.profileID && $0.tabID == held.tabID })
        else { return }
        _ = await sendRPC(
            to: held.profileID,
            method: "tab.detach",
            params: .object(["tabId": .number(Double(held.tabID))]))
    }

    /// Focuses the Chrome profile & tab shown in a `BrowserLiveTile` when the user clicks it.
    func focusTab(profileID: String, tabID: Int) async {
        _ = await sendRPC(
            to: profileID,
            method: "tabs.focus",
            params: .object(["tabId": .number(Double(tabID))]))
    }

    func handleIncomingLine(_ line: Data, from profileKey: String) {
        let decoded: JSONValue
        do {
            decoded = try WireCoding.decode(JSONValue.self, from: line)
        } catch {
            return
        }
        guard case .object(let dict) = decoded else { return }

        if case .number(let rawID) = dict["id"] {
            let reqID = Int(rawID)
            guard pending[reqID]?.profileKey == profileKey,
                let entry = pending.removeValue(forKey: reqID)
            else { return }
            entry.timeout?.cancel()
            if case .string(let message) = dict["error"] {
                let type: ProblemType =
                    switch dict["errorName"]?.stringValue {
                    case "TimeoutError": .deadlineReached
                    case "UploadUnconfirmedError", "UploadReceiptUnconfirmedError", "DownloadUnconfirmedError":
                        .outcomeUnknown
                    case "AbortError": .userActing
                    case "UnsavedChangesError": .appChanged
                    default: .internalError
                    }
                // A guarded departure never started. A transaction can already have
                // edited the page before reaching that same check.
                let blocked =
                    (type == .userActing && entry.method == "tabs.close")
                    || (type == .appChanged
                        && ["tabs.close", "tab.goto", "tab.reload", "tab.back", "tab.forward"].contains(entry.method))
                let effect: Problem.Effect = blocked ? .none : Self.interruptedEffect(entry.method)
                entry.continuation.resume(returning: .failure(Problem(type, detail: message, effect: effect)))
            } else if let result = dict["result"] {
                entry.continuation.resume(returning: .success(result))
            } else {
                entry.continuation.resume(
                    returning: .failure(
                        Problem(
                            .internalError, detail: "The browser sent an incomplete reply. Check the tab.",
                            effect: Self.interruptedEffect(entry.method))))
            }
            return
        }

        guard case .string(let event) = dict["event"] else { return }
        switch event {
        case "hello":
            guard let link = links[profileKey] else { return }
            if case .string(let browser) = dict["browser"], !browser.isEmpty { link.browser = browser }
            let id = (UUID(uuidString: stringField(decoded, "instanceId"))?.uuidString ?? link.key).lowercased()
            guard link.instanceID == nil || link.instanceID == id else { return }
            link.instanceID = id
            let label = String(stringField(decoded, "profile").prefix(40)).trimmingCharacters(
                in: .whitespacesAndNewlines)
            link.profile = label.isEmpty || label.contains(":") ? "Profile \(id.prefix(8))" : ElementText.clean(label)
            link.verifiedUploads = dict["verifiedUploads"] == .bool(true)
            link.uploadReceipts = dict["uploadReceipts"] == .bool(true)
            if case .bool(let allowed) = dict["fileAccessAllowed"] { link.fileAccessAllowed = allowed }
            updateTabs(for: profileKey, from: decoded)
            Log.ui.info(
                "Connected browser profile: \(link.browser, privacy: .public) — \(link.profile, privacy: .public)")
        case "user_acted":
            if case .number(let rawTab) = dict["tabId"] {
                let tabID = Int(rawTab)
                for (session, var state) in sessionTabs where state.profileID == profileKey && state.tabID == tabID {
                    state.userActed = true
                    sessionTabs[session] = state
                }
            }
        case "tab_detached":
            if case .number(let rawTab) = dict["tabId"] {
                let tabID = Int(rawTab)
                for (session, state) in sessionTabs where state.profileID == profileKey && state.tabID == tabID {
                    onLiveEnded(session)
                }
            }
        case "screencast_frame":
            if case .number(let rawTab) = dict["tabId"], case .string(let b64) = dict["jpegBase64"],
                let data = Data(base64Encoded: b64),
                let source = CGImageSourceCreateWithData(data as CFData, nil),
                let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            {
                let tabID = Int(rawTab)
                for (session, state) in sessionTabs where state.profileID == profileKey && state.tabID == tabID {
                    onLiveFrame(
                        BrowserLiveFrame(
                            session: session,
                            nameTag: state.nameTag,
                            profileID: profileKey,
                            tabID: tabID,
                            title: state.title,
                            image: image))
                }
            }
        default:
            break
        }
    }

    func sendRPC(to profileKey: String, method: String, params: JSONValue) async -> Result<JSONValue, Problem> {
        let deadline = BrowserCallContext.deadline
        if let deadline, deadline.remaining <= .zero {
            return .failure(Problem(.deadlineReached, detail: "The command expired before it reached the browser."))
        }
        guard let link = links[profileKey] else {
            return .failure(Problem(.appNotFound, detail: "That browser profile disconnected."))
        }
        if Self.interruptedEffect(method) != .none,
            !["tab.detach", "tab.attach", "tabs.focus"].contains(method),
            let tab = intField(params, "tabId"),
            let active = sessionTabs.values.first(where: {
                $0.profileID == profileKey && $0.tabID == tab && $0.userActed
            }),
            let problem = checkYielded(active)?.problem
        {
            return .failure(problem)
        }
        let id = nextRequestID
        nextRequestID += 1
        let payload = JSONValue.object([
            "id": .number(Double(id)),
            "method": .string(method),
            "params": params,
        ])
        let encoded: Data
        do {
            encoded = try WireCoding.encodeLine(payload)
        } catch {
            return .failure(Problem(.internalError, detail: "Could not encode browser command."))
        }
        guard link.descriptor.writeAll(encoded) else {
            return .failure(Problem(.appNotFound, detail: "Could not send command to the browser extension."))
        }
        return await withCheckedContinuation { continuation in
            var timeoutTask: Task<Void, Never>?
            if let deadline {
                let wait = deadline.remaining
                timeoutTask = Task { [weak self] in
                    do {
                        try await Task.sleep(for: wait)
                    } catch {
                        return
                    }
                    await self?.expirePendingRPC(id: id, method: method)
                }
            }
            pending[id] = PendingRPC(
                method: method, profileKey: profileKey, continuation: continuation, timeout: timeoutTask)
        }
    }

    private func expirePendingRPC(id: Int, method: String) {
        guard let entry = pending.removeValue(forKey: id) else { return }
        entry.timeout?.cancel()
        entry.continuation.resume(returning: .failure(Self.rpcTimedOut(method: method)))
    }

    private func failPendingRPCs(forProfile profileKey: String) {
        let matchingIDs = pending.compactMap { $0.value.profileKey == profileKey ? $0.key : nil }
        for id in matchingIDs {
            guard let entry = pending.removeValue(forKey: id) else { continue }
            entry.timeout?.cancel()
            let effect = Self.interruptedEffect(entry.method)
            let problem = Problem(
                effect == .none ? .appNotFound : .outcomeUnknown,
                detail: "The browser disconnected. Check the tab before repeating the command.", effect: effect)
            entry.continuation.resume(returning: .failure(problem))
        }
    }

    private static func interruptedEffect(_ method: String) -> Problem.Effect {
        switch method {
        case "tabs.list", "tab.state", "tab.read", "tab.screenshot", "tab.network", "tab.readSelection",
            "tab.webmcp.list":
            .none
        default: .unknown
        }
    }

    private static func rpcTimedOut(method: String) -> Problem {
        let readOnly = interruptedEffect(method) == .none
        return Problem(
            .deadlineReached,
            detail: readOnly
                ? "The browser command (\(method)) reached its time limit before finishing. Front Desk is still running — retry or shorten the wait."
                : "The browser command (\(method)) reached its time limit before finishing. Front Desk is still running — check `computer tab state` before repeating it.",
            effect: readOnly ? .none : .unknown)
    }

    func resolveTarget(tabID: Int?, session: SessionKey, nameTag: String) async -> SessionTabState? {
        if let tabID {
            if let existing = sessionTabs[session], existing.tabID == tabID { return existing }
            if let (profileID, tab) = await findTab(tabID: tabID, profileFilter: nil) {
                let state = SessionTabState(
                    profileID: profileID, tabID: tabID, title: tab.title, url: tab.url, nameTag: nameTag)
                sessionTabs[session] = state
                return state
            }
            return nil
        }
        return sessionTabs[session]
    }

    func findTab(tabID: Int, profileFilter: String?) async -> (String, BrowserTabInfo)? {
        let keys = matchingProfileKeys(filter: profileFilter)
        var match: (String, BrowserTabInfo)?
        for key in keys {
            if keys.count > 1 || links[key]?.tabs.contains(where: { $0.tabID == tabID }) != true {
                guard case .success(let value) = await sendRPC(to: key, method: "tabs.list", params: .object([:]))
                else { return nil }
                updateTabs(for: key, from: value)
            }
            if let found = links[key]?.tabs.first(where: { $0.tabID == tabID }) {
                guard match == nil else { return nil }
                match = (key, found)
            }
        }
        return match
    }

    func matchingProfileKeys(filter: String?) -> [String] {
        let connected = links.values.filter { $0.instanceID != nil }
        guard let filter else { return connected.map(\.key) }
        let needle = filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        // A stale selector must never resolve to a different account by substring.
        return connected.filter {
            $0.slug.lowercased() == needle || $0.key.lowercased() == needle
                || $0.profile.lowercased() == needle || $0.browser.lowercased() == needle
        }.map(\.key)
    }

    func resolveProfileKey(filter: String?) -> String? {
        let matches = matchingProfileKeys(filter: filter)
        return matches.count == 1 ? matches.first : nil
    }

    func profileSelectionFailure() -> BrowserReply {
        BrowserReply(
            output: "",
            problem: Problem(
                .appNotFound,
                detail: "Choose one connected profile. Run `computer browsers` and use its ID with --profile."))
    }

    func updateTabs(for profileKey: String, from value: JSONValue) {
        guard let link = links[profileKey],
            case .object(let dict) = value,
            case .array(let items) = dict["tabs"]
        else { return }
        let browser = link.browser
        let profile = link.profile
        link.tabs = items.compactMap { item -> BrowserTabInfo? in
            guard let tabID = intField(item, "tabId") else { return nil }
            return BrowserTabInfo(
                profileID: profileKey,
                browser: browser,
                profile: profile,
                tabID: tabID,
                windowID: intField(item, "windowId") ?? -1,
                title: stringField(item, "title"),
                url: stringField(item, "url"),
                active: boolField(item, "active"),
                pinned: boolField(item, "pinned"),
                attached: boolField(item, "attached"))
        }
    }

    func decodeElements(from value: JSONValue, state: inout SessionTabState) -> [BrowserElement] {
        guard case .object(let dict) = value, case .array(let raw) = dict["elements"] else { return [] }
        // Retain IDs only while their nodes survive consecutive snapshots. A
        // disappeared control must never be addressable from a stale handle.
        let old = state.elementByBackend
        state.elementByBackend = [:]
        state.backendByElement.removeAll(keepingCapacity: true)
        var out: [BrowserElement] = []
        for item in raw {
            guard let backendID = intField(item, "backendNodeId"), state.elementByBackend[backendID] == nil else {
                continue
            }
            let id: ElementID
            if let existing = old[backendID] {
                id = existing
            } else {
                id = ElementID(nextElementID)
                nextElementID += 1
            }
            state.elementByBackend[backendID] = id
            state.backendByElement[id] = backendID
            var states: [String] = []
            if case .object(let obj) = item, case .array(let arr) = obj["states"] {
                for s in arr {
                    if case .string(let label) = s { states.append(label) }
                }
            }
            let depth: Int
            if let parsedDepth = intField(item, "depth") {
                depth = parsedDepth
            } else {
                depth = 0
            }
            out.append(
                BrowserElement(
                    id: id,
                    backendNodeID: backendID,
                    role: stringField(item, "role"),
                    title: stringField(item, "title"),
                    value: stringField(item, "value"),
                    description: stringField(item, "description"),
                    editable: boolField(item, "editable"),
                    states: states,
                    depth: depth))
        }
        return out
    }

    func diff(previous: [BrowserElement], current: [BrowserElement]) -> [String] {
        let prevByID = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0) })
        let currByID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        var lines: [String] = []
        for el in current {
            if let old = prevByID[el.id] {
                if old != el { lines.append("~ \(el.line)") }
            } else {
                lines.append("+ \(el.line)")
            }
        }
        for old in previous where currByID[old.id] == nil {
            lines.append("- \(old.id.rawValue) \(old.role) \"\(old.title)\"")
        }
        return lines
    }

    func noTabSelected() -> BrowserReply {
        BrowserReply(
            output: "",
            problem: Problem(
                .appNotChosen,
                detail:
                    "No browser tab is selected. Run `computer tabs`, then `computer tab <id>` or `computer tab new <url>`."
            ))
    }

    func staleElement(_ id: ElementID) -> BrowserReply {
        BrowserReply(
            output: "",
            problem: Problem(
                .elementGone,
                detail: "Element \(id.rawValue) is not in the current tab state. Run `computer tab state` to refresh."))
    }

    func stringField(_ value: JSONValue, _ key: String) -> String {
        guard case .object(let dict) = value, case .string(let s) = dict[key] else { return String() }
        return s
    }

    func intField(_ value: JSONValue, _ key: String) -> Int? {
        guard case .object(let dict) = value, case .number(let n) = dict[key] else { return nil }
        return Int(n)
    }

    func boolField(_ value: JSONValue, _ key: String) -> Bool {
        guard case .object(let dict) = value, case .bool(let b) = dict[key] else { return false }
        return b
    }
}
