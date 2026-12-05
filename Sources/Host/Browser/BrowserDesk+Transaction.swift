// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire

extension BrowserDesk {
    func handleTransaction(
        tabID: Int?,
        profile: String?,
        url: String?,
        foreground: Bool,
        closeAfter: Bool,
        stepsJSON: String,
        session: SessionKey,
        nameTag: String
    ) async -> BrowserReply {
        if let url, let blocked = protection.match(urlString: url) {
            return BrowserReply(output: "", problem: Problem(.appProtected, detail: blocked.reason))
        }
        let parsedSteps: [JSONValue]
        do {
            parsedSteps = try WireCoding.decode([JSONValue].self, from: Data(stepsJSON.utf8))
        } catch {
            return BrowserReply(
                output: "", problem: Problem(.invalidCommand, detail: "Transaction steps must be a valid JSON array."))
        }
        if let violation = validateTransactionSteps(parsedSteps) {
            return BrowserReply(output: "", problem: violation)
        }

        let profileID: String
        var resolvedTabID = tabID
        if let existingTabID = tabID {
            guard let target = await resolveTarget(tabID: existingTabID, session: session, nameTag: nameTag) else {
                return noTabSelected()
            }
            if let yielded = checkYielded(target) { return yielded }
            profileID = target.profileID
            resolvedTabID = target.tabID
        } else if url == nil {
            guard let target = sessionTabs[session] else { return noTabSelected() }
            if let yielded = checkYielded(target) { return yielded }
            profileID = target.profileID
            resolvedTabID = target.tabID
        } else {
            guard let matched = resolveProfileKey(filter: profile) else {
                return BrowserReply(
                    output: "",
                    problem: Problem(.appNotFound, detail: "No connected browser profile matched that name."))
            }
            profileID = matched
        }

        return await executeTransactionSteps(
            profileID: profileID,
            initialTabID: resolvedTabID,
            url: url,
            foreground: foreground,
            closeAfter: closeAfter,
            steps: parsedSteps,
            session: session,
            nameTag: nameTag)
    }

    private func executeTransactionSteps(
        profileID: String,
        initialTabID: Int?,
        url: String?,
        foreground: Bool,
        closeAfter: Bool,
        steps: [JSONValue],
        session: SessionKey,
        nameTag: String
    ) async -> BrowserReply {
        var workingSteps = steps
        var cursor = 0
        var activeTabID = initialTabID
        var openURL = url
        var collectedOutputs: [JSONValue] = []
        var healedSteps: [JSONValue] = []
        var totalDurationMs = 0
        var lastResult: JSONValue = .object([:])
        var healCount = 0

        while cursor <= workingSteps.count {
            let nextAssertIndex = workingSteps[cursor...].firstIndex { stepOp($0) == "assert" }
            let sliceEnd = nextAssertIndex ?? workingSteps.count
            let chunk = Array(workingSteps[cursor..<sliceEnd])
            let isFinalChunk = nextAssertIndex == nil
            let shouldCloseNow = closeAfter && isFinalChunk

            if !chunk.isEmpty || activeTabID == nil || shouldCloseNow {
                let preparedChunk = resolveElementIDs(in: chunk, session: session)
                var rpcParams: [String: JSONValue] = [
                    "steps": .array(preparedChunk),
                    "nameTag": .string(nameTag),
                    "closeAfter": .bool(shouldCloseNow),
                    "foreground": .bool(foreground),
                    "group": .bool(true),
                ]
                if let budgetMs = BrowserCallContext.remainingBudgetMs {
                    rpcParams["budgetMs"] = .number(Double(budgetMs))
                }
                if let tab = activeTabID {
                    rpcParams["tabId"] = .number(Double(tab))
                } else if let openURL {
                    rpcParams["url"] = .string(openURL)
                }

                switch await sendRPC(to: profileID, method: "tab.tx", params: .object(rpcParams)) {
                case .failure(let problem):
                    return BrowserReply(output: "", problem: problem)
                case .success(let value):
                    lastResult = value
                    if let tab = intField(value, "tabId") { activeTabID = tab }
                    openURL = nil
                    if let ms = intField(value, "durationMs") { totalDurationMs += ms }
                    if case .object(let obj) = value, case .array(let outs) = obj["outputs"] {
                        collectedOutputs.append(contentsOf: outs)
                    }

                    if !boolField(value, "ok") {
                        if let failedOffset = intField(value, "failedStep"),
                            let tab = activeTabID,
                            healCount < 4,
                            let patched = await attemptSelfHeal(
                                profileID: profileID,
                                tabID: tab,
                                failure: value,
                                originalStep: chunk.indices.contains(failedOffset) ? chunk[failedOffset] : nil)
                        {
                            let absoluteIndex = cursor + failedOffset
                            workingSteps[absoluteIndex] = patched.step
                            healedSteps.append(patched.note)
                            healCount += 1
                            cursor = absoluteIndex
                            continue
                        }
                        if closeAfter, let tab = activeTabID, !boolField(value, "closed") {
                            _ = await sendRPC(
                                to: profileID, method: "tab.close", params: .object(["tabId": .number(Double(tab))]))
                            sessionTabs.removeValue(forKey: session)
                            onLiveEnded(session)
                        }
                        let reason = stringField(value, "reason")
                        let detail = reason.isEmpty ? "Transaction stopped before completion." : reason
                        let problemType: ProblemType = boolField(value, "timedOut") ? .deadlineReached : .internalError
                        return BrowserReply(
                            output: "",
                            problem: Problem(problemType, detail: detail, effect: .partial),
                            data: value)
                    }
                }
            }

            if let assertIdx = nextAssertIndex {
                guard let tab = activeTabID else {
                    return BrowserReply(
                        output: "", problem: Problem(.internalError, detail: "Assertion had no active tab."))
                }
                switch await runAssertStep(profileID: profileID, tabID: tab, step: workingSteps[assertIdx]) {
                case .failure(let problem):
                    return BrowserReply(output: "", problem: problem)
                case .success(let outputValue):
                    collectedOutputs.append(outputValue)
                }
                cursor = assertIdx + 1
                if cursor == workingSteps.count && !closeAfter { break }
            } else {
                break
            }
        }

        let closed = boolField(lastResult, "closed")
        let finalTitle = stringField(lastResult, "title")
        let finalURL = stringField(lastResult, "url")

        if closed {
            sessionTabs.removeValue(forKey: session)
            onLiveEnded(session)
        } else if let tab = activeTabID {
            var state =
                sessionTabs[session]
                ?? SessionTabState(
                    profileID: profileID, tabID: tab, title: finalTitle, url: finalURL, nameTag: nameTag)
            state.profileID = profileID
            state.tabID = tab
            state.title = finalTitle
            state.url = finalURL
            state.nameTag = nameTag
            if case .object(let obj) = lastResult, let rawState = obj["state"] {
                state.lastElements = decodeElements(from: rawState, state: &state)
            }
            sessionTabs[session] = state
        }

        var summary: [String: JSONValue] = [
            "ok": .bool(true),
            "title": .string(finalTitle),
            "url": .string(finalURL),
            "stepCount": .number(Double(workingSteps.count)),
            "durationMs": .number(Double(totalDurationMs)),
            "closed": .bool(closed),
            "outputs": .array(collectedOutputs),
        ]
        if let tab = activeTabID { summary["tabId"] = .number(Double(tab)) }
        if !healedSteps.isEmpty { summary["healed"] = .array(healedSteps) }

        let text = formatTransactionOutput(
            tabID: activeTabID,
            title: finalTitle,
            url: finalURL,
            stepCount: workingSteps.count,
            durationMs: totalDurationMs,
            closed: closed,
            outputs: collectedOutputs,
            elements: closed ? [] : (sessionTabs[session]?.lastElements ?? []))
        return BrowserReply(output: text, data: .object(summary))
    }

    func handleParallel(
        profile: String?,
        tasksJSON: String,
        session: SessionKey,
        nameTag: String
    ) async -> BrowserReply {
        let tasks: [JSONValue]
        do {
            tasks = try WireCoding.decode([JSONValue].self, from: Data(tasksJSON.utf8))
        } catch {
            return BrowserReply(
                output: "", problem: Problem(.invalidCommand, detail: "Parallel tasks must be a valid JSON array."))
        }
        guard !tasks.isEmpty else {
            return BrowserReply(
                output: "", problem: Problem(.invalidCommand, detail: "Parallel tasks cannot be empty."))
        }
        for task in tasks {
            if case .object(let dict) = task {
                if let url = dict["url"]?.stringValue, let blocked = protection.match(urlString: url) {
                    return BrowserReply(output: "", problem: Problem(.appProtected, detail: blocked.reason))
                }
                if case .array(let nested) = dict["steps"], let violation = validateTransactionSteps(nested) {
                    return BrowserReply(output: "", problem: violation)
                }
            }
        }
        guard let profileID = resolveProfileKey(filter: profile) else {
            return BrowserReply(
                output: "",
                problem: Problem(.appNotFound, detail: "No connected browser profile matched that name."))
        }
        var rpcParams: [String: JSONValue] = ["tasks": .array(tasks), "nameTag": .string(nameTag)]
        if let budgetMs = BrowserCallContext.remainingBudgetMs {
            rpcParams["budgetMs"] = .number(Double(budgetMs))
        }
        switch await sendRPC(to: profileID, method: "tabs.parallel", params: .object(rpcParams)) {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success(let value):
            return BrowserReply(output: renderJSON(value), data: value)
        }
    }

    func handleRead(
        tabID: Int?, what: String, selector: String?, session: SessionKey, nameTag: String
    ) async
        -> BrowserReply
    {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: nameTag) else {
            return noTabSelected()
        }
        var params: [String: JSONValue] = [
            "tabId": .number(Double(active.tabID)),
            "what": .string(what),
        ]
        if let selector, !selector.isEmpty { params["selector"] = .string(selector) }
        switch await sendRPC(to: active.profileID, method: "tab.read", params: .object(params)) {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success(let value):
            let payload: JSONValue
            if case .object(let obj) = value, let inner = obj["value"] {
                payload = inner
            } else {
                payload = value
            }
            let output = payload.stringValue ?? renderJSON(payload)
            return BrowserReply(output: output, data: payload)
        }
    }

    func handleNetwork(tabID: Int?, session: SessionKey, nameTag: String) async -> BrowserReply {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: nameTag) else {
            return noTabSelected()
        }
        switch await sendRPC(
            to: active.profileID,
            method: "tab.network",
            params: .object(["tabId": .number(Double(active.tabID))]))
        {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success(let value):
            guard case .object(let obj) = value, case .array(let reqs) = obj["requests"], !reqs.isEmpty else {
                return BrowserReply(output: "No API requests recorded yet.", data: .array([]))
            }
            let lines = reqs.map { item -> String in
                let method = stringField(item, "method")
                let status = intField(item, "status").map(String.init) ?? "-"
                let url = stringField(item, "url")
                return "\(method) [\(status)] \(url)"
            }
            return BrowserReply(output: lines.joined(separator: "\n"), data: .array(reqs))
        }
    }

    func handleFetch(
        tabID: Int?,
        url: String,
        method: String,
        body: String?,
        headersJSON: String?,
        session: SessionKey,
        nameTag: String
    ) async -> BrowserReply {
        if let blocked = protection.match(urlString: url) {
            return BrowserReply(output: "", problem: Problem(.appProtected, detail: blocked.reason))
        }
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: nameTag) else {
            return noTabSelected()
        }
        var params: [String: JSONValue] = [
            "tabId": .number(Double(active.tabID)),
            "url": .string(url),
            "method": .string(method),
        ]
        if let body { params["body"] = .string(body) }
        if let headersJSON, !headersJSON.isEmpty {
            do {
                params["headers"] = try WireCoding.decode(JSONValue.self, from: Data(headersJSON.utf8))
            } catch {
                return BrowserReply(
                    output: "", problem: Problem(.invalidCommand, detail: "Invalid JSON headers for tab.fetch."))
            }
        }
        switch await sendRPC(to: active.profileID, method: "tab.fetch", params: .object(params)) {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success(let value):
            return BrowserReply(output: renderJSON(value), data: value)
        }
    }

    struct TabScreenshotData {
        let data: Data
        let base64: String
        let width: Double
        let height: Double
    }

    private struct HealedStep {
        let step: JSONValue
        let note: JSONValue
    }

    func captureTabScreenshot(profileID: String, tabID: Int) async -> Result<TabScreenshotData, Problem> {
        switch await sendRPC(
            to: profileID,
            method: "tab.screenshot",
            params: .object(["tabId": .number(Double(tabID)), "quality": .number(80)]))
        {
        case .failure(let problem):
            return .failure(problem)
        case .success(let value):
            let b64 = stringField(value, "jpegBase64")
            guard let bytes = Data(base64Encoded: b64) else {
                return .failure(Problem(.internalError, detail: "Browser returned an invalid screenshot."))
            }
            let width = Double(intField(value, "width") ?? 1280)
            let height = Double(intField(value, "height") ?? 800)
            return .success(TabScreenshotData(data: bytes, base64: b64, width: width, height: height))
        }
    }

    private func attemptSelfHeal(
        profileID: String,
        tabID: Int,
        failure: JSONValue,
        originalStep: JSONValue?
    ) async -> HealedStep? {
        guard case .object(var stepDict) = originalStep else { return nil }
        let op = stepOp(.object(stepDict))

        if boolField(failure, "ambiguous"),
            JevConfig.load().isReady,
            case .object(let failObj) = failure,
            case .array(let candidates) = failObj["candidates"],
            candidates.count >= 2
        {
            var criteria: [String: String] = [:]
            var coordByKey: [String: (Double, Double)] = [:]
            for (idx, cand) in candidates.enumerated() {
                guard case .object(let candDict) = cand,
                    let x = candDict["x"]?.numberValue,
                    let y = candDict["y"]?.numberValue
                else { continue }
                let key = "c\(idx)"
                let label = stringField(cand, "label")
                let role = stringField(cand, "role")
                criteria[key] = "\(role) \"\(label)\" at (\(Int(x)), \(Int(y)))"
                coordByKey[key] = (x, y)
            }
            let targetDesc = renderJSON(stepDict["target"] ?? .null)
            if case .success(let pick) = await JevClient().choose(
                state: "Disambiguating \(op) target \(targetDesc) on a web page.",
                instructions: "Choose the UI control that best matches the intended target.",
                criteria: criteria),
                let coords = coordByKey[pick.choice]
            {
                stepDict["target"] = .array([.number(coords.0), .number(coords.1)])
                return HealedStep(
                    step: .object(stepDict),
                    note: .object([
                        "via": .string("jev-choice"),
                        "choice": .string(pick.choice),
                        "confidence": .number(pick.confidence),
                    ]))
            }
        }

        if boolField(failure, "notFound"), op == "click", let targetText = stepDict["target"]?.stringValue {
            if case .success(let shot) = await captureTabScreenshot(profileID: profileID, tabID: tabID) {
                if case .success(let blocks) = ScreenOCR.recognize(
                    imageData: shot.data, viewportWidth: shot.width, viewportHeight: shot.height),
                    let match = ScreenOCR.findMatch(targetText, in: blocks)
                {
                    stepDict["target"] = .array([.number(match.x), .number(match.y)])
                    return HealedStep(
                        step: .object(stepDict),
                        note: .object(["via": .string("ocr"), "text": .string(match.text)]))
                }
                if JevConfig.load().isReady,
                    case .success(let box) = await JevClient().locate(
                        imageBase64: shot.base64,
                        instructions: "Locate the UI element to click: \(targetText)")
                {
                    let pt = box.centerPoint(viewportWidth: shot.width, viewportHeight: shot.height)
                    stepDict["target"] = .array([.number(pt.x), .number(pt.y)])
                    return HealedStep(
                        step: .object(stepDict),
                        note: .object(["via": .string("jev-box"), "confidence": .number(box.confidence)]))
                }
            }
        }
        return nil
    }

    private func runAssertStep(profileID: String, tabID: Int, step: JSONValue) async -> Result<JSONValue, Problem> {
        let assertion: String
        if case .object(let dict) = step,
            let text = dict["assertion"]?.stringValue ?? dict["text"]?.stringValue ?? dict["instructions"]?.stringValue
        {
            assertion = text
        } else {
            return .failure(Problem(.invalidCommand, detail: "Assert step requires an assertion string."))
        }
        guard !assertion.isEmpty else {
            return .failure(Problem(.invalidCommand, detail: "Assert step requires an assertion string."))
        }
        let pageText: String
        switch await sendRPC(
            to: profileID,
            method: "tab.read",
            params: .object(["tabId": .number(Double(tabID)), "what": .string("text")]))
        {
        case .failure(let problem):
            return .failure(problem)
        case .success(let val):
            if case .object(let obj) = val, let s = obj["value"]?.stringValue {
                pageText = s
            } else {
                pageText = renderJSON(val)
            }
        }

        if JevConfig.load().isReady {
            switch await JevClient().verify(state: pageText, assertion: assertion) {
            case .failure(let problem):
                return .failure(problem)
            case .success(let prob):
                if prob < 0.6 {
                    return .failure(
                        Problem(
                            .internalError,
                            detail: "Assertion failed (Jev probability \(String(format: "%.2f", prob))): \(assertion)"))
                }
                return .success(
                    .object([
                        "op": .string("assert"),
                        "via": .string("jev-noul"),
                        "assertion": .string(assertion),
                        "probability": .number(prob),
                        "passed": .bool(true),
                    ]))
            }
        }

        if !pageText.lowercased().contains(assertion.lowercased()) {
            return .failure(Problem(.internalError, detail: "Assertion failed: page did not contain \"\(assertion)\"."))
        }
        return .success(
            .object([
                "op": .string("assert"),
                "via": .string("dom-text"),
                "assertion": .string(assertion),
                "passed": .bool(true),
            ]))
    }

    private func resolveElementIDs(in steps: [JSONValue], session: SessionKey) -> [JSONValue] {
        guard let map = sessionTabs[session]?.backendByElement, !map.isEmpty else { return steps }
        return steps.map { step in
            guard case .object(var dict) = step,
                let rawID = dict["elementId"]?.numberValue,
                let backendID = map[ElementID(Int(rawID))]
            else { return step }
            dict["backendNodeId"] = .number(Double(backendID))
            return .object(dict)
        }
    }

    private func stepOp(_ step: JSONValue) -> String {
        guard case .object(let dict) = step else { return String() }
        if let op = dict["op"]?.stringValue { return op.lowercased() }
        if let action = dict["action"]?.stringValue { return action.lowercased() }
        return String()
    }

    private func validateTransactionSteps(_ steps: [JSONValue]) -> Problem? {
        for step in steps {
            guard case .object(let obj) = step else { continue }
            let op = stepOp(step)
            if op == "goto" || op == "navigate" || op == "fetch",
                let stepURL = obj["url"]?.stringValue,
                let blocked = protection.match(urlString: stepURL)
            {
                return Problem(.appProtected, detail: blocked.reason)
            }
            if op == "upload" {
                var paths: [String] = []
                if case .array(let arr) = obj["files"] {
                    paths = arr.compactMap(\.stringValue)
                } else if let one = obj["files"]?.stringValue ?? obj["file"]?.stringValue {
                    paths = [one]
                }
                for path in paths {
                    if !FileManager.default.fileExists(atPath: path) {
                        return Problem(.invalidCommand, detail: "File not found: \(path). Pass an absolute path.")
                    }
                }
            }
        }
        return nil
    }

    private func formatTransactionOutput(
        tabID: Int?,
        title: String,
        url: String,
        stepCount: Int,
        durationMs: Int,
        closed: Bool,
        outputs: [JSONValue],
        elements: [BrowserElement]
    ) -> String {
        let tabLabel = tabID.map { "Tab \($0)" } ?? "Tab"
        let closedTag = closed ? " [closed]" : String()
        var lines: [String] = [
            "\(tabLabel): \(title) (\(url)) — \(stepCount) step(s) in \(durationMs)ms\(closedTag)"
        ]
        if !outputs.isEmpty {
            lines.append(renderJSON(.array(outputs)))
        } else if !elements.isEmpty {
            lines.append(contentsOf: elements.map(\.line))
        }
        return lines.joined(separator: "\n")
    }
}
