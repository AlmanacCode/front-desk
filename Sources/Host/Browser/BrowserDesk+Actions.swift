// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire

extension BrowserDesk {
    /// Executes one browser request from `computer` CLI or `computer js`.
    func run(
        _ action: BrowserAction,
        session: SessionKey,
        agent: Agent,
        deadline: Deadline? = nil,
        emit: Bool = true,
        profileKey: String? = nil
    ) async -> BrowserReply {
        let reply = await BrowserCallContext.$deadline.withValue(deadline) {
            await BrowserCallContext.$profileKey.withValue(profileKey) {
                await executeAction(action, session: session, agent: agent)
            }
        }
        if !emit || reply.problem != nil { sessionTabs[session]?.shown = false }
        // A form can replace its controls even when an upload or batch stops.
        // Invalidate the old handles. Only the next read should fetch a new tree.
        if let problem = reply.problem, problem.effect != .none {
            sessionTabs[session]?.lastElements.removeAll()
            sessionTabs[session]?.backendByElement.removeAll()
            sessionTabs[session]?.elementByBackend.removeAll()
        }
        return reply
    }

    private func executeAction(
        _ action: BrowserAction,
        session: SessionKey,
        agent: Agent
    ) async -> BrowserReply {
        let nameTag = agent.name
        guard stops.admit(session, agent: agent, at: .now) else {
            return BrowserReply(
                output: "",
                problem: Problem(
                    .userStopped, detail: "Stopped by the user. Start a new task or wait until they ask again."))
        }
        if case .skill(let op, let name, let payloadJSON) = action {
            return await handleSkill(op: op, name: name, payloadJSON: payloadJSON, session: session, nameTag: nameTag)
        }
        if case .jev(let op, let payloadJSON) = action {
            return await handleJev(op: op, payloadJSON: payloadJSON, session: session, nameTag: nameTag)
        }
        guard !links.isEmpty else {
            return BrowserReply(
                output: "",
                problem: Problem(
                    .appNotFound,
                    detail:
                        "No browser extension is connected. For open Chrome windows use computer.app('Google Chrome',{emit:false}).windowHandles() and each handle.app.tabStrip()."
                ))
        }

        if let key = BrowserCallContext.profileKey, links[key]?.instanceID == nil {
            return profileSelectionFailure()
        }
        switch action {
        case .listBrowsers:
            return await handleListBrowsers()
        case .resolveBrowser(let filter):
            // Use the same account selection as opening a tab. Looking up an
            // identity needs no page reads, even if a renderer is busy.
            guard let key = resolveProfileKey(filter: filter), let link = links[key] else {
                return profileSelectionFailure()
            }
            return BrowserReply(output: link.slug, data: .string(link.slug))
        case .listTabs(let profileFilter):
            return await handleListTabs(profileFilter: profileFilter)
        case .openTab(let url, let profileFilter, let foreground, let preferDownloads):
            return await handleOpenTab(
                url: url, profileFilter: profileFilter, foreground: foreground,
                preferDownloads: preferDownloads == true, session: session, nameTag: nameTag)
        case .selectTab(let tabID, let profileFilter):
            return await handleSelectTab(tabID: tabID, profileFilter: profileFilter, session: session, nameTag: nameTag)
        case .state(let tabID, let full, let withShot):
            return await handleState(
                tabID: tabID, full: full, withScreenshot: withShot, session: session, nameTag: nameTag)
        case .find(let tabID, let words):
            return await handleFind(tabID: tabID, words: words, session: session, nameTag: nameTag)
        case .screenshot(let tabID, let outFile, let region):
            return await handleScreenshot(tabID: tabID, file: outFile, session: session, region: region)
        case .click(let tabID, let target, let options):
            return await handleClick(tabID: tabID, target: target, options: options, session: session, nameTag: nameTag)
        case .set(let tabID, let id, let text):
            return await handleSet(tabID: tabID, id: id, text: text, session: session, nameTag: nameTag)
        case .type(let tabID, let text):
            return await handleText(tabID: tabID, method: "tab.type", text: text, session: session)
        case .paste(let tabID, let text):
            return await handleText(tabID: tabID, method: "tab.paste", text: text, session: session)
        case .key(let tabID, let chords):
            return await handleKey(tabID: tabID, chords: chords, session: session)
        case .scroll(let tabID, let target, let direction, let pages):
            return await handleScroll(
                tabID: tabID, target: target, direction: direction, pages: pages, session: session, nameTag: nameTag)
        case .drag(let tabID, let from, let to):
            return await handleDrag(tabID: tabID, from: from, to: to, session: session, nameTag: nameTag)
        case .upload(let tabID, let target, let files):
            return await handleUpload(tabID: tabID, target: target, files: files, session: session, nameTag: nameTag)
        case .goto(let tabID, let url):
            return await handleGoto(tabID: tabID, url: url, session: session, nameTag: nameTag)
        case .back(let tabID):
            return await handleNav(tabID: tabID, method: "tab.back", session: session, nameTag: nameTag)
        case .forward(let tabID):
            return await handleNav(tabID: tabID, method: "tab.forward", session: session, nameTag: nameTag)
        case .reload(let tabID):
            return await handleNav(tabID: tabID, method: "tab.reload", session: session, nameTag: nameTag)
        case .eval(let tabID, let expression):
            return await handleEval(tabID: tabID, expression: expression, session: session)
        case .readSelection(let tabID):
            return await handleReadSelection(tabID: tabID, session: session)
        case .webmcpList(let tabID):
            return await handleWebMCPList(tabID: tabID, session: session)
        case .webmcpCall(let tabID, let tool, let inputJSON):
            return await handleWebMCPCall(tabID: tabID, tool: tool, inputJSON: inputJSON, session: session)
        case .focus(let tabID):
            return await handleSimple(tabID: tabID, method: "tabs.focus", label: "Focused tab.", session: session)
        case .close(let tabID):
            return await handleClose(tabID: tabID, session: session)
        case .detach(let tabID):
            return await handleDetach(tabID: tabID, session: session)
        case .transaction(let tabID, let profile, let url, let foreground, let closeAfter, let stepsJSON):
            return await handleTransaction(
                tabID: tabID, profile: profile, url: url, foreground: foreground, closeAfter: closeAfter,
                stepsJSON: stepsJSON, session: session, nameTag: nameTag)
        case .parallel(let profile, let tasksJSON):
            return await handleParallel(profile: profile, tasksJSON: tasksJSON, session: session, nameTag: nameTag)
        case .read(let tabID, let what, let selector):
            return await handleRead(tabID: tabID, what: what, selector: selector, session: session, nameTag: nameTag)
        case .ocr(let tabID, let query):
            return await handleOCR(tabID: tabID, query: query, session: session, nameTag: nameTag)
        case .clickText(let tabID, let text):
            return await handleClickText(tabID: tabID, text: text, session: session, nameTag: nameTag)
        case .network(let tabID, let download):
            return await handleNetwork(tabID: tabID, download: download, session: session, nameTag: nameTag)
        case .fetch(let tabID, let url, let method, let body, let headersJSON):
            return await handleFetch(
                tabID: tabID, url: url, method: method, body: body, headersJSON: headersJSON, session: session,
                nameTag: nameTag)
        case .skill(let op, let name, let payloadJSON):
            return await handleSkill(op: op, name: name, payloadJSON: payloadJSON, session: session, nameTag: nameTag)
        case .jev(let op, let payloadJSON):
            return await handleJev(op: op, payloadJSON: payloadJSON, session: session, nameTag: nameTag)
        }
    }

    func handleListBrowsers() async -> BrowserReply {
        var refreshed: Set<String> = []
        for key in matchingProfileKeys(filter: nil) {
            if await refreshTabs(for: key) == nil { refreshed.insert(key) }
        }
        let orderedLinks = links.values.filter { $0.instanceID != nil }.sorted {
            ($0.browser, $0.profile) < ($1.browser, $1.profile)
        }
        let lines = orderedLinks.map { link in
            let count = refreshed.contains(link.key) ? "\(link.tabs.count) tabs" : "tabs unavailable"
            let uploads = BrowserUpload.Availability(verified: link.verifiedUploads, fileAccess: link.fileAccessAllowed)
            return
                "\(link.slug)  \(link.browser) — \(link.profile)  (\(count), uploads:\(uploads.rawValue))"
        }
        let data = JSONValue.array(
            orderedLinks.map { link in
                .object([
                    "id": .string(link.slug),
                    "key": .string(link.key),
                    "browser": .string(link.browser),
                    "profile": .string(link.profile),
                    "fileAccessAllowed": .bool(link.fileAccessAllowed),
                    "verifiedUploads": .bool(link.verifiedUploads),
                    "uploadReceipts": .bool(link.uploadReceipts),
                    "tabCount": refreshed.contains(link.key) ? .number(Double(link.tabs.count)) : .null,
                ])
            })
        return BrowserReply(output: lines.joined(separator: "\n"), data: data)
    }

    func handleListTabs(profileFilter: String?) async -> BrowserReply {
        var all: [BrowserTabInfo] = []
        let keys = matchingProfileKeys(filter: profileFilter)
        if profileFilter != nil && keys.count != 1 { return profileSelectionFailure() }
        for key in keys {
            if let problem = await refreshTabs(for: key) {
                return BrowserReply(output: "", problem: problem)
            }
            if let link = links[key] { all.append(contentsOf: link.tabs) }
        }
        let lines = all.map { tab in
            let flags = [tab.active ? "active" : nil, tab.attached ? "attached" : nil].compactMap { $0 }
            let suffix = flags.isEmpty ? "" : " [\(flags.joined(separator: ","))]"
            return "\(tab.tabID)  [\(tab.browser) — \(tab.profile)]  \(tab.title)  (\(tab.url))\(suffix)"
        }
        let data = JSONValue.array(
            all.map { tab in
                .object([
                    "profileId": .string(tab.profileID),
                    "browser": .string(tab.browser),
                    "profile": .string(tab.profile),
                    "tabId": .number(Double(tab.tabID)),
                    "title": .string(tab.title),
                    "url": .string(tab.url),
                    "active": .bool(tab.active),
                    "attached": .bool(tab.attached),
                ])
            })
        return BrowserReply(
            output: lines.isEmpty ? "No open tabs found." : lines.joined(separator: "\n"), data: data)
    }

    func handleOpenTab(
        url: String,
        profileFilter: String?,
        foreground: Bool,
        preferDownloads: Bool,
        session: SessionKey,
        nameTag: String
    ) async -> BrowserReply {
        if let blocked = protection.match(urlString: url) {
            return BrowserReply(output: "", problem: Problem(.appProtected, detail: blocked.reason))
        }
        guard let profileID = resolveProfileKey(filter: profileFilter) else {
            return profileSelectionFailure()
        }
        let params: JSONValue = .object([
            "url": .string(url),
            "foreground": .bool(foreground),
            "group": .bool(true),
            "attach": .bool(true),
            "liveStream": .bool(!foreground),
            "returnState": .bool(true),
        ])
        if preferDownloads && foreground {
            return BrowserReply(
                output: "", problem: Problem(.invalidCommand, detail: "Use a background tab for downloads."))
        }
        let method = preferDownloads ? "tabs.openForDownload" : "tabs.open"
        switch await sendRPC(to: profileID, method: method, params: params) {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success(let value):
            guard let tabID = intField(value, "tabId") else {
                return BrowserReply(
                    output: "", problem: Problem(.internalError, detail: "Browser did not return a tab ID."))
            }
            let title = stringField(value, "title")
            let finalURL = stringField(value, "url")
            var state = SessionTabState(
                profileID: profileID, tabID: tabID, title: title, url: finalURL, nameTag: nameTag)
            if case .object(let obj) = value, let rawState = obj["state"] {
                let elements = decodeElements(from: rawState, state: &state)
                state.lastElements = elements
                state.shown = true
                sessionTabs[session] = state
                var out: [String] = ["Tab \(tabID): \(title) (\(finalURL))"]
                out.append(contentsOf: elements.map(\.line))
                return BrowserReply(output: out.joined(separator: "\n"), data: state.handle)
            }
            sessionTabs[session] = state
            return await handleState(
                tabID: tabID, full: true, withScreenshot: false, session: session, nameTag: nameTag)
        }
    }

    func handleSelectTab(
        tabID: Int,
        profileFilter: String?,
        session: SessionKey,
        nameTag: String
    ) async -> BrowserReply {
        let bound = BrowserCallContext.profileKey
        if let profileFilter {
            guard let key = resolveProfileKey(filter: profileFilter), bound == nil || bound == key else {
                return profileSelectionFailure()
            }
        }
        guard let (profileID, tab) = await findTab(tabID: tabID, profileFilter: bound ?? profileFilter),
            bound == nil || profileID == bound
        else {
            return BrowserReply(
                output: "",
                problem: Problem(
                    .appNotFound, detail: "Tab \(tabID) was not found. Run `computer tabs` to list open tabs."))
        }
        if let blocked = protection.match(urlString: tab.url) {
            return BrowserReply(output: "", problem: Problem(.appProtected, detail: blocked.reason))
        }
        sessionTabs[session] = SessionTabState(
            profileID: profileID, tabID: tabID, title: tab.title, url: tab.url, nameTag: nameTag)
        _ = await sendRPC(
            to: profileID,
            method: "tab.attach",
            params: .object(["tabId": .number(Double(tabID)), "nameTag": .string(nameTag)]))
        if !tab.active {
            _ = await sendRPC(
                to: profileID,
                method: "tab.screencast.start",
                params: .object(["tabId": .number(Double(tabID))]))
        }
        return await handleState(
            tabID: tabID, full: true, withScreenshot: false, session: session, nameTag: nameTag)
    }

    func handleState(
        tabID: Int?,
        full: Bool,
        withScreenshot: Bool,
        session: SessionKey,
        nameTag: String
    ) async -> BrowserReply {
        guard let target = await resolveTarget(tabID: tabID, session: session, nameTag: nameTag) else {
            return noTabSelected()
        }
        switch await sendRPC(
            to: target.profileID,
            method: "tab.state",
            params: .object(["tabId": .number(Double(target.tabID))]))
        {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success(let value):
            let title = stringField(value, "title")
            let url = stringField(value, "url")
            if let blocked = protection.match(urlString: url) {
                return BrowserReply(output: "", problem: Problem(.appProtected, detail: blocked.reason))
            }
            guard var state = sessionTabs[session], state.profileID == target.profileID, state.tabID == target.tabID
            else { return noTabSelected() }
            state.title = title
            state.url = url
            let elements = decodeElements(from: value, state: &state)
            let previous = state.shown && state.url == target.url ? state.lastElements : []
            state.shown = true
            state.lastElements = elements
            let yieldedNote = state.userActed ? "\n[note] User interacted with this tab." : ""
            state.userActed = false
            sessionTabs[session] = state

            var out: [String] = ["Tab \(state.tabID): \(title) (\(url))"]
            if case .object(let obj) = value, case .string(let cell) = obj["selectedCell"], !cell.isEmpty {
                out.append("Selected cell: \(cell)")
            }
            if case .object(let obj) = value, case .object(let ws) = obj["googleWorkspace"],
                case .string(let exportURL) = ws["exportURL"]
            {
                out.append("Google Workspace export: \(exportURL)")
            }
            if case .object(let obj) = value, case .object(let dlg) = obj["lastDialog"],
                case .string(let msg) = dlg["message"], !msg.isEmpty
            {
                out.append("Dismissed dialog: \"\(msg)\"")
            }

            if full || previous.isEmpty {
                out.append(contentsOf: elements.map(\.line))
            } else {
                let diffLines = diff(previous: previous, current: elements)
                if diffLines.isEmpty {
                    out.append("(no changes)")
                } else {
                    out.append(contentsOf: diffLines)
                }
            }

            var result = BrowserReply(output: out.joined(separator: "\n") + yieldedNote, data: state.handle)
            if withScreenshot {
                let shotReply = await handleScreenshot(tabID: state.tabID, file: nil, session: session)
                if shotReply.problem != nil { return shotReply }
                result = BrowserReply(output: result.output + "\n" + shotReply.output)
                result.image = shotReply.image
            }
            return result
        }
    }

    func handleFind(tabID: Int?, words: String, session: SessionKey, nameTag: String) async -> BrowserReply {
        guard let target = await resolveTarget(tabID: tabID, session: session, nameTag: nameTag) else {
            return noTabSelected()
        }
        if target.lastElements.isEmpty {
            // An implicit refresh must not reclaim a tab from its owner.
            if let yielded = checkYielded(target) { return yielded }
            let reply = await handleState(
                tabID: target.tabID, full: true, withScreenshot: false, session: session, nameTag: nameTag)
            if reply.problem != nil { return reply }
        }
        let needles = words.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let current = sessionTabs[session]?.lastElements ?? []
        let matches = current.filter { el in
            let hay = el.line.lowercased()
            return needles.allSatisfy { hay.contains($0) }
        }
        if matches.isEmpty {
            return BrowserReply(output: "No elements matched \"\(words)\".", data: .array([]))
        }
        return BrowserReply(
            output: matches.map(\.line).joined(separator: "\n"),
            data: .array(matches.map(\.jsonValue)))
    }

    func handleScreenshot(
        tabID: Int?, file: String?, session: SessionKey, region: [Int]? = nil
    ) async -> BrowserReply {
        guard let target = await resolveTarget(tabID: tabID, session: session, nameTag: "Front Desk") else {
            return noTabSelected()
        }
        switch await captureTabScreenshot(profileID: target.profileID, tabID: target.tabID, region: region) {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success(let shot):
            let width = Int(shot.width)
            let height = Int(shot.height)
            let destination: URL
            if let file {
                destination = URL(filePath: file)
            } else {
                let dir = caches.appending(path: "browser-\(target.tabID)", directoryHint: .isDirectory)
                do {
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                } catch {
                    return BrowserReply(
                        output: "", problem: Problem(.internalError, detail: "Could not save screenshot."))
                }
                destination = dir.appending(path: "tab-\(target.tabID)-\(UUID().uuidString).jpg")
            }
            do {
                try shot.data.write(to: destination, options: .atomic)
            } catch {
                return BrowserReply(
                    output: "", problem: Problem(.internalError, detail: "Could not write screenshot file."))
            }
            let path = destination.path(percentEncoded: false)
            let origin = region.map { " at viewport (\($0[0]), \($0[1]))" } ?? String()
            var reply = BrowserReply(
                output: "Screenshot: \(path) (\(width)x\(height))\(origin)",
                data: .object([
                    "path": .string(path),
                    "width": .number(Double(width)),
                    "height": .number(Double(height)),
                ]))
            reply.image = ScriptImage(
                file: ScreenshotFile(path: path, width: width, height: height), jpeg: shot.base64)
            return reply
        }
    }
}
