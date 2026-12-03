// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire

extension BrowserDesk {
    func handleOCR(tabID: Int?, query: String?, session: SessionKey, nameTag: String) async -> BrowserReply {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: nameTag) else {
            return noTabSelected()
        }
        switch await captureTabScreenshot(profileID: active.profileID, tabID: active.tabID) {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success(let shot):
            switch ScreenOCR.recognize(imageData: shot.data, viewportWidth: shot.width, viewportHeight: shot.height) {
            case .failure(let problem):
                return BrowserReply(output: "", problem: problem)
            case .success(let blocks):
                let match = query.flatMap { ScreenOCR.findMatch($0, in: blocks) }
                let encodedBlocks: [JSONValue] = blocks.map { block in
                    .object([
                        "text": .string(block.text),
                        "x": .number(block.x),
                        "y": .number(block.y),
                        "width": .number(block.width),
                        "height": .number(block.height),
                        "confidence": .number(block.confidence),
                    ])
                }
                var data: [String: JSONValue] = [
                    "width": .number(shot.width),
                    "height": .number(shot.height),
                    "blocks": .array(encodedBlocks),
                ]
                if let match {
                    data["match"] = .object([
                        "text": .string(match.text),
                        "x": .number(match.x),
                        "y": .number(match.y),
                        "confidence": .number(match.confidence),
                    ])
                }
                let lines: [String]
                if let match {
                    lines = ["Match: \"\(match.text)\" @ (\(Int(match.x)), \(Int(match.y)))"]
                } else {
                    lines = blocks.map { "\"\($0.text)\" @ (\(Int($0.x)), \(Int($0.y)))" }
                }
                let text = lines.isEmpty ? "No text recognized on screen." : lines.joined(separator: "\n")
                return BrowserReply(output: text, data: .object(data))
            }
        }
    }

    func handleClickText(tabID: Int?, text: String, session: SessionKey, nameTag: String) async -> BrowserReply {
        guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: nameTag) else {
            return noTabSelected()
        }
        if let yielded = checkYielded(active) { return yielded }
        switch await captureTabScreenshot(profileID: active.profileID, tabID: active.tabID) {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success(let shot):
            var point: ScreenshotPoint?
            var methodUsed = "ocr"
            if case .success(let blocks) = ScreenOCR.recognize(
                imageData: shot.data, viewportWidth: shot.width, viewportHeight: shot.height),
                let match = ScreenOCR.findMatch(text, in: blocks)
            {
                point = ScreenshotPoint(x: match.x, y: match.y)
            } else if JevConfig.load().isReady {
                if case .success(let box) = await JevClient().locate(
                    imageBase64: shot.base64, instructions: "Click the control labeled: \(text)")
                {
                    point = box.centerPoint(viewportWidth: shot.width, viewportHeight: shot.height)
                    methodUsed = "jev-box"
                }
            }
            guard let pt = point else {
                return BrowserReply(
                    output: "",
                    problem: Problem(.elementGone, detail: "Could not locate \"\(text)\" visually on the page."))
            }
            let clickParams: JSONValue = .object([
                "tabId": .number(Double(active.tabID)),
                "x": .number(pt.x),
                "y": .number(pt.y),
                "button": .string("left"),
                "count": .number(1),
                "modifiers": .array([]),
                "nameTag": .string(nameTag),
            ])
            switch await sendRPC(to: active.profileID, method: "tab.click", params: clickParams) {
            case .failure(let problem):
                return BrowserReply(output: "", problem: problem)
            case .success:
                let stateReply = await handleState(
                    tabID: active.tabID, full: false, withScreenshot: false, session: session, nameTag: nameTag)
                let note = "Clicked \"\(text)\" via \(methodUsed) at (\(Int(pt.x)), \(Int(pt.y)))."
                let combined = stateReply.output.isEmpty ? note : "\(note)\n\(stateReply.output)"
                return BrowserReply(
                    output: combined,
                    problem: stateReply.problem,
                    data: .object([
                        "method": .string(methodUsed),
                        "x": .number(pt.x),
                        "y": .number(pt.y),
                    ]))
            }
        }
    }

    func handleSkill(
        op: String,
        name: String?,
        payloadJSON: String?,
        session: SessionKey,
        nameTag: String
    ) async -> BrowserReply {
        switch op.lowercased() {
        case "list":
            let all = skills.list()
            let items: [JSONValue] = all.map { skill in
                .object([
                    "name": .string(skill.name),
                    "url": skill.url.map(JSONValue.string) ?? .null,
                    "steps": .number(Double(skill.steps.count)),
                    "closeAfter": .bool(skill.closeAfter),
                    "updatedAt": .string(skill.updatedAt),
                ])
            }
            let lines = all.map { skill -> String in
                let suffix = skill.url.map { ", \($0)" } ?? String()
                return "\(skill.name)  (\(skill.steps.count) steps\(suffix))"
            }
            return BrowserReply(
                output: lines.isEmpty ? "No saved skills yet." : lines.joined(separator: "\n"),
                data: .array(items))
        case "delete":
            guard let name, !name.isEmpty else {
                return BrowserReply(output: "", problem: Problem(.invalidCommand, detail: "Skill delete needs a name."))
            }
            let removed = skills.delete(name: name)
            return BrowserReply(
                output: removed ? "Deleted skill \"\(name)\"." : "Skill \"\(name)\" was not found.",
                data: .object(["deleted": .bool(removed)]))
        case "save":
            guard let name, !name.isEmpty, let payloadJSON else {
                return BrowserReply(
                    output: "", problem: Problem(.invalidCommand, detail: "Skill save needs a name and JSON spec."))
            }
            let spec: JSONValue
            do {
                spec = try WireCoding.decode(JSONValue.self, from: Data(payloadJSON.utf8))
            } catch {
                return BrowserReply(
                    output: "", problem: Problem(.invalidCommand, detail: "Skill spec must be valid JSON."))
            }
            guard case .object(let obj) = spec, case .array(let steps) = obj["steps"], !steps.isEmpty else {
                return BrowserReply(
                    output: "", problem: Problem(.invalidCommand, detail: "Skill spec needs a non-empty steps array."))
            }
            let saved = SavedSkill(
                name: name,
                profile: obj["profile"]?.stringValue,
                url: obj["url"]?.stringValue,
                closeAfter: obj["close"]?.boolValue ?? obj["closeAfter"]?.boolValue ?? false,
                steps: steps,
                updatedAt: ISO8601DateFormatter().string(from: Date()))
            switch skills.save(saved) {
            case .failure(let problem):
                return BrowserReply(output: "", problem: problem)
            case .success:
                return BrowserReply(
                    output: "Saved skill \"\(name)\" (\(steps.count) steps).",
                    data: .object(["name": .string(name), "steps": .number(Double(steps.count))]))
            }
        case "run":
            guard let name, !name.isEmpty else {
                return BrowserReply(output: "", problem: Problem(.invalidCommand, detail: "Skill run needs a name."))
            }
            guard let skill = skills.load(name: name) else {
                return BrowserReply(
                    output: "", problem: Problem(.invalidCommand, detail: "Skill \"\(name)\" was not found."))
            }
            guard !links.isEmpty else {
                return BrowserReply(
                    output: "",
                    problem: Problem(
                        .appNotFound,
                        detail:
                            "No browser extension is connected. Load the Front Desk extension in Chrome (chrome://extensions) and make sure Chrome is open."
                    ))
            }
            var paramsMap: [String: String] = [:]
            if let payloadJSON, !payloadJSON.isEmpty {
                do {
                    let decoded = try WireCoding.decode(JSONValue.self, from: Data(payloadJSON.utf8))
                    if case .object(let dict) = decoded {
                        for (k, v) in dict {
                            if let s = v.stringValue {
                                paramsMap[k] = s
                            } else if let n = v.numberValue {
                                paramsMap[k] = String(n)
                            } else if let b = v.boolValue {
                                paramsMap[k] = b ? "true" : "false"
                            }
                        }
                    }
                } catch {
                    return BrowserReply(
                        output: "", problem: Problem(.invalidCommand, detail: "Skill parameters must be a JSON object.")
                    )
                }
            }
            let substitutedURL = skill.url.map { SkillStore.substituteString($0, params: paramsMap) }
            let substitutedSteps = skill.steps.map { SkillStore.substitute($0, params: paramsMap) }
            let encodedSteps: String
            do {
                let data = try WireCoding.encodeLine(JSONValue.array(substitutedSteps))
                encodedSteps = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
            } catch {
                return BrowserReply(
                    output: "", problem: Problem(.internalError, detail: "Could not encode skill steps."))
            }
            return await handleTransaction(
                tabID: nil,
                profile: skill.profile,
                url: substitutedURL,
                foreground: false,
                closeAfter: skill.closeAfter,
                stepsJSON: encodedSteps,
                session: session,
                nameTag: nameTag)
        default:
            return BrowserReply(
                output: "", problem: Problem(.invalidCommand, detail: "Unknown skill operation \"\(op)\"."))
        }
    }

    func handleJev(op: String, payloadJSON: String, session: SessionKey, nameTag: String) async -> BrowserReply {
        let payload: [String: JSONValue]
        if payloadJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload = [:]
        } else {
            do {
                let decoded = try WireCoding.decode(JSONValue.self, from: Data(payloadJSON.utf8))
                if case .object(let dict) = decoded {
                    payload = dict
                } else {
                    payload = [:]
                }
            } catch {
                return BrowserReply(
                    output: "", problem: Problem(.invalidCommand, detail: "Jev payload must be a JSON object."))
            }
        }

        switch op.lowercased() {
        case "status":
            let cfg = JevConfig.load()
            let hasKey = !cfg.apiKey.isEmpty
            let statusText =
                cfg.isReady
                ? "Jev is enabled (model: \(cfg.model))."
                : (cfg.enabled
                    ? "Jev is enabled, but no API key is set. Add one in Settings or set TYPESAFE_API_KEY."
                    : "Jev is off (opt-in). Turn on Use Jev in Settings or run `computer jev enable`.")
            return BrowserReply(
                output: statusText,
                data: .object([
                    "enabled": .bool(cfg.enabled),
                    "ready": .bool(cfg.isReady),
                    "hasKey": .bool(hasKey),
                    "model": .string(cfg.model),
                ]))
        case "enable":
            let key = payload["apiKey"]?.stringValue
            JevConfig.save(enabled: true, apiKey: key)
            let cfg = JevConfig.load()
            return BrowserReply(
                output: cfg.isReady
                    ? "Jev enabled and ready (\(cfg.model))."
                    : "Jev enabled. Set an API key in Settings or TYPESAFE_API_KEY.",
                data: .object(["enabled": .bool(cfg.enabled), "ready": .bool(cfg.isReady)]))
        case "disable":
            JevConfig.save(enabled: false)
            return BrowserReply(
                output: "Jev disabled.",
                data: .object(["enabled": .bool(false), "ready": .bool(false)]))
        case "choose":
            guard let state = payload["state"]?.stringValue,
                let instructions = payload["instructions"]?.stringValue,
                case .object(let rawCriteria) = payload["criteria"]
            else {
                return BrowserReply(
                    output: "",
                    problem: Problem(.invalidCommand, detail: "jev.choose needs state, instructions, and criteria."))
            }
            var criteria: [String: String] = [:]
            for (k, v) in rawCriteria {
                if let s = v.stringValue { criteria[k] = s }
            }
            switch await JevClient().choose(state: state, instructions: instructions, criteria: criteria) {
            case .failure(let problem):
                return BrowserReply(output: "", problem: problem)
            case .success(let res):
                return BrowserReply(
                    output: "\(res.choice) (\(Int((res.confidence * 100).rounded()))%)",
                    data: .object([
                        "choice": .string(res.choice),
                        "confidence": .number(res.confidence),
                        "probabilities": .object(res.probabilities.mapValues(JSONValue.number)),
                    ]))
            }
        case "verify":
            guard let state = payload["state"]?.stringValue,
                let assertion = payload["assertion"]?.stringValue ?? payload["instructions"]?.stringValue
            else {
                return BrowserReply(
                    output: "", problem: Problem(.invalidCommand, detail: "jev.verify needs state and assertion."))
            }
            switch await JevClient().verify(state: state, assertion: assertion) {
            case .failure(let problem):
                return BrowserReply(output: "", problem: problem)
            case .success(let prob):
                return BrowserReply(
                    output: "noul=\(String(format: "%.3f", prob)) (\(prob >= 0.7 ? "likely true" : "uncertain/false"))",
                    data: .object(["probability": .number(prob), "passed": .bool(prob >= 0.7)]))
            }
        case "locate":
            guard let instructions = payload["instructions"]?.stringValue else {
                return BrowserReply(
                    output: "", problem: Problem(.invalidCommand, detail: "jev.locate needs instructions."))
            }
            let tabID = payload["tabId"]?.numberValue.map(Int.init)
            let base64: String
            let width: Double
            let height: Double
            if let rawImage = payload["imageBase64"]?.stringValue, !rawImage.isEmpty {
                base64 = rawImage
                width = payload["width"]?.numberValue ?? 1280
                height = payload["height"]?.numberValue ?? 800
            } else {
                guard let active = await resolveTarget(tabID: tabID, session: session, nameTag: nameTag) else {
                    return noTabSelected()
                }
                switch await captureTabScreenshot(profileID: active.profileID, tabID: active.tabID) {
                case .failure(let problem): return BrowserReply(output: "", problem: problem)
                case .success(let shot):
                    base64 = shot.base64
                    width = shot.width
                    height = shot.height
                }
            }
            switch await JevClient().locate(imageBase64: base64, instructions: instructions) {
            case .failure(let problem):
                return BrowserReply(output: "", problem: problem)
            case .success(let box):
                let center = box.centerPoint(viewportWidth: width, viewportHeight: height)
                return BrowserReply(
                    output:
                        "box center=(\(Int(center.x)), \(Int(center.y))) confidence=\(String(format: "%.2f", box.confidence))",
                    data: .object([
                        "x": .number(center.x),
                        "y": .number(center.y),
                        "left": .number(box.left),
                        "top": .number(box.top),
                        "right": .number(box.right),
                        "bottom": .number(box.bottom),
                        "confidence": .number(box.confidence),
                    ]))
            }
        default:
            return BrowserReply(
                output: "", problem: Problem(.invalidCommand, detail: "Unknown Jev operation \"\(op)\"."))
        }
    }
}
