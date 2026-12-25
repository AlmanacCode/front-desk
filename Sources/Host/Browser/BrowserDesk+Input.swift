// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire

extension BrowserDesk {
    func checkYielded(_ state: SessionTabState) -> BrowserReply? {
        guard state.userActed else { return nil }
        return BrowserReply(
            output: "",
            problem: Problem(
                .userActing,
                detail:
                    "The person interacted with tab \(state.tabID). Wait for them, then read `computer tab state` before acting again."
            ))
    }

    func handleClick(
        tabID: Int?,
        target: Target,
        options: Click,
        session: SessionKey,
        nameTag: String
    ) async -> BrowserReply {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: nameTag) else {
            return noTabSelected()
        }
        if let yielded = checkYielded(active) { return yielded }
        var params: [String: JSONValue] = [
            "tabId": .number(Double(active.tabID)),
            "button": .string(options.button.rawValue),
            "count": .number(Double(options.count)),
            "modifiers": .array(options.modifiers.map { .string($0.rawValue) }),
            "nameTag": .string(nameTag),
        ]
        switch target {
        case .element(let id):
            guard let backend = active.backendByElement[id] else { return staleElement(id) }
            params["backendNodeId"] = .number(Double(backend))
        case .point(let pt):
            params["x"] = .number(pt.x)
            params["y"] = .number(pt.y)
        }
        switch await sendRPC(to: active.profileID, method: "tab.click", params: .object(params)) {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success:
            return await handleState(
                tabID: active.tabID, full: false, withScreenshot: false, session: session, nameTag: nameTag)
        }
    }

    func handleSet(
        tabID: Int?,
        id: ElementID,
        text: String,
        session: SessionKey,
        nameTag: String
    ) async -> BrowserReply {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: nameTag) else {
            return noTabSelected()
        }
        if let yielded = checkYielded(active) { return yielded }
        guard let backend = active.backendByElement[id] else { return staleElement(id) }
        let params: JSONValue = .object([
            "tabId": .number(Double(active.tabID)),
            "backendNodeId": .number(Double(backend)),
            "text": .string(text),
            "nameTag": .string(nameTag),
        ])
        switch await sendRPC(to: active.profileID, method: "tab.set", params: params) {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success:
            return await handleState(
                tabID: active.tabID, full: false, withScreenshot: false, session: session, nameTag: nameTag)
        }
    }

    func handleText(tabID: Int?, method: String, text: String, session: SessionKey) async -> BrowserReply {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: Product.name) else {
            return noTabSelected()
        }
        if let yielded = checkYielded(active) { return yielded }
        let params: JSONValue = .object(["tabId": .number(Double(active.tabID)), "text": .string(text)])
        switch await sendRPC(to: active.profileID, method: method, params: params) {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success:
            return await handleState(
                tabID: active.tabID, full: false, withScreenshot: false, session: session, nameTag: active.nameTag)
        }
    }

    func handleKey(tabID: Int?, chords: [KeyChord], session: SessionKey) async -> BrowserReply {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: Product.name) else {
            return noTabSelected()
        }
        if let yielded = checkYielded(active) { return yielded }
        let encodedChords = JSONValue.array(
            chords.map { chord in
                .object([
                    "key": .string(chord.key.description),
                    "modifiers": .array(chord.modifiers.map { .string($0.rawValue) }),
                ])
            })
        let params: JSONValue = .object(["tabId": .number(Double(active.tabID)), "chords": encodedChords])
        switch await sendRPC(to: active.profileID, method: "tab.key", params: params) {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success:
            return await handleState(
                tabID: active.tabID, full: false, withScreenshot: false, session: session, nameTag: active.nameTag)
        }
    }

    func handleScroll(
        tabID: Int?,
        target: Target,
        direction: ScrollDirection,
        pages: Int,
        session: SessionKey,
        nameTag: String
    ) async -> BrowserReply {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: nameTag) else {
            return noTabSelected()
        }
        var params: [String: JSONValue] = [
            "tabId": .number(Double(active.tabID)),
            "direction": .string(direction.rawValue),
            "pages": .number(Double(pages)),
            "nameTag": .string(nameTag),
        ]
        switch target {
        case .element(let id):
            guard let backend = active.backendByElement[id] else { return staleElement(id) }
            params["backendNodeId"] = .number(Double(backend))
        case .point(let pt):
            params["x"] = .number(pt.x)
            params["y"] = .number(pt.y)
        }
        switch await sendRPC(to: active.profileID, method: "tab.scroll", params: .object(params)) {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success:
            return await handleState(
                tabID: active.tabID, full: false, withScreenshot: false, session: session, nameTag: nameTag)
        }
    }

    func handleDrag(
        tabID: Int?,
        from: ScreenshotPoint,
        to: ScreenshotPoint,
        session: SessionKey,
        nameTag: String
    ) async -> BrowserReply {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: nameTag) else {
            return noTabSelected()
        }
        let params: JSONValue = .object([
            "tabId": .number(Double(active.tabID)),
            "fromX": .number(from.x),
            "fromY": .number(from.y),
            "toX": .number(to.x),
            "toY": .number(to.y),
            "nameTag": .string(nameTag),
        ])
        switch await sendRPC(to: active.profileID, method: "tab.drag", params: params) {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success:
            return await handleState(
                tabID: active.tabID, full: false, withScreenshot: false, session: session, nameTag: nameTag)
        }
    }

    func handleUpload(
        tabID: Int?,
        target: Target,
        files: [String],
        session: SessionKey,
        nameTag: String
    ) async -> BrowserReply {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: nameTag) else {
            return noTabSelected()
        }
        if let yielded = checkYielded(active) { return yielded }
        guard links[active.profileID]?.verifiedUploads == true else { return BrowserUpload.unsupported }
        let resolved: [String]
        do {
            resolved = try BrowserUpload.resolve(files, downloads: links[active.profileID]?.downloads[session] ?? [])
        } catch { return BrowserReply(output: "", problem: error) }
        var params: [String: JSONValue] = [
            "tabId": .number(Double(active.tabID)),
            "files": .array(resolved.map { .string($0) }),
            "nameTag": .string(nameTag),
        ]
        switch target {
        case .element(let id):
            guard let backend = active.backendByElement[id] else { return staleElement(id) }
            params["backendNodeId"] = .number(Double(backend))
        case .point(let pt):
            params["x"] = .number(pt.x)
            params["y"] = .number(pt.y)
        }
        switch await sendRPC(to: active.profileID, method: "tab.upload", params: .object(params)) {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success(let value):
            guard boolField(value, "verified"), intField(value, "uploaded") == files.count else {
                return BrowserReply(
                    output: "",
                    problem: Problem(
                        .outcomeUnknown, detail: "Check the form before continuing. Do not repeat the upload.",
                        effect: .unknown))
            }
            return BrowserReply(output: "Verified \(files.count) selected file(s) in Chrome.")
        }
    }

    func handleGoto(tabID: Int?, url: String, session: SessionKey, nameTag: String) async -> BrowserReply {
        if let blocked = protection.match(urlString: url) {
            return BrowserReply(output: "", problem: Problem(.appProtected, detail: blocked.reason))
        }
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: nameTag) else {
            return noTabSelected()
        }
        let params: JSONValue = .object(["tabId": .number(Double(active.tabID)), "url": .string(url)])
        switch await sendRPC(to: active.profileID, method: "tab.goto", params: params) {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success:
            return await handleState(
                tabID: active.tabID, full: true, withScreenshot: false, session: session, nameTag: nameTag)
        }
    }

    func handleNav(tabID: Int?, method: String, session: SessionKey, nameTag: String) async -> BrowserReply {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: nameTag) else {
            return noTabSelected()
        }
        switch await sendRPC(
            to: active.profileID, method: method, params: .object(["tabId": .number(Double(active.tabID))]))
        {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success:
            return await handleState(
                tabID: active.tabID, full: true, withScreenshot: false, session: session, nameTag: nameTag)
        }
    }

    func handleEval(tabID: Int?, expression: String, session: SessionKey) async -> BrowserReply {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: Product.name) else {
            return noTabSelected()
        }
        let params: JSONValue = .object(["tabId": .number(Double(active.tabID)), "expression": .string(expression)])
        switch await sendRPC(to: active.profileID, method: "tab.eval", params: params) {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success(let value):
            return BrowserReply(output: renderJSON(value), data: value)
        }
    }

    func handleReadSelection(tabID: Int?, session: SessionKey) async -> BrowserReply {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: Product.name) else {
            return noTabSelected()
        }
        switch await sendRPC(
            to: active.profileID,
            method: "tab.readSelection",
            params: .object(["tabId": .number(Double(active.tabID))]))
        {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success(let value):
            let text = stringField(value, "selectedText")
            return BrowserReply(output: text.isEmpty ? "(no selection)" : text, data: value)
        }
    }

    func handleWebMCPList(tabID: Int?, session: SessionKey) async -> BrowserReply {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: Product.name) else {
            return noTabSelected()
        }
        switch await sendRPC(
            to: active.profileID,
            method: "tab.webmcp.list",
            params: .object(["tabId": .number(Double(active.tabID))]))
        {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success(let value):
            return BrowserReply(output: renderJSON(value), data: value)
        }
    }

    func handleWebMCPCall(
        tabID: Int?,
        tool: String,
        inputJSON: String,
        session: SessionKey
    ) async -> BrowserReply {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: Product.name) else {
            return noTabSelected()
        }
        let inputValue: JSONValue
        do {
            inputValue = try WireCoding.decode(JSONValue.self, from: Data(inputJSON.utf8))
        } catch {
            return BrowserReply(
                output: "", problem: Problem(.invalidCommand, detail: "Invalid JSON arguments for WebMCP tool."))
        }
        let params: JSONValue = .object([
            "tabId": .number(Double(active.tabID)),
            "tool": .string(tool),
            "input": inputValue,
        ])
        switch await sendRPC(to: active.profileID, method: "tab.webmcp.call", params: params) {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success(let value):
            return BrowserReply(output: renderJSON(value), data: value)
        }
    }

    func handleSimple(tabID: Int?, method: String, label: String, session: SessionKey) async -> BrowserReply {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: Product.name) else {
            return noTabSelected()
        }
        switch await sendRPC(
            to: active.profileID, method: method, params: .object(["tabId": .number(Double(active.tabID))]))
        {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success:
            return BrowserReply(output: label)
        }
    }

    func handleClose(tabID: Int?, session: SessionKey) async -> BrowserReply {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: Product.name) else {
            return noTabSelected()
        }
        switch await sendRPC(
            to: active.profileID, method: "tabs.close", params: .object(["tabId": .number(Double(active.tabID))]))
        {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success:
            if sessionTabs[session]?.profileID == active.profileID && sessionTabs[session]?.tabID == active.tabID {
                sessionTabs.removeValue(forKey: session)
                onLiveEnded(session)
            }
            return BrowserReply(output: "Closed tab \(active.tabID).")
        }
    }

    func handleDetach(tabID: Int?, session: SessionKey) async -> BrowserReply {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: Product.name) else {
            return noTabSelected()
        }
        sessionTabs.removeValue(forKey: session)
        onLiveEnded(session)
        switch await sendRPC(
            to: active.profileID, method: "tab.detach", params: .object(["tabId": .number(Double(active.tabID))]))
        {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success:
            return BrowserReply(output: "Detached from tab \(active.tabID).")
        }
    }
}
