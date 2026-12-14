// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire

extension BrowserDesk {
    func handleParallel(
        profile: String?,
        tasksJSON: String,
        session: SessionKey,
        nameTag: String
    ) async -> BrowserReply {
        var tasks: [JSONValue]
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
        guard let profileID = resolveProfileKey(filter: profile) else {
            return profileSelectionFailure()
        }
        // A chooser belongs to the tab. Two concurrent sequences on the same
        // tab can otherwise attach one task's files to the other task's form.
        var targets = Set<Int>()
        for index in tasks.indices {
            guard case .object(var dict) = tasks[index] else {
                return BrowserReply(
                    output: "", problem: Problem(.invalidCommand, detail: "Use one object per tab task."))
            }
            if let requested = dict["profile"], requested != .null {
                guard let filter = requested.stringValue, resolveProfileKey(filter: filter) == profileID else {
                    return BrowserReply(
                        output: "",
                        problem: Problem(
                            .invalidCommand, detail: "Use one profile for all parallel tabs. No tasks started."))
                }
            }
            if let id = dict["tabId"], id != .null {
                guard case .number(let raw) = id, let tab = Int(exactly: raw), tab > 0 else {
                    return BrowserReply(output: "", problem: Problem(.invalidCommand, detail: "Use a numeric tab ID."))
                }
                guard targets.insert(tab).inserted else {
                    return BrowserReply(
                        output: "",
                        problem: Problem(
                            .invalidCommand, detail: "Combine the steps for tab \(tab) into one task. No tasks started."
                        ))
                }
            }
            if let url = dict["url"]?.stringValue, let blocked = protection.match(urlString: url) {
                return BrowserReply(output: "", problem: Problem(.appProtected, detail: blocked.reason))
            }
            if let steps = dict["steps"] {
                guard case .array(var nested) = steps else {
                    return BrowserReply(
                        output: "", problem: Problem(.invalidCommand, detail: "Use an array of steps for each tab."))
                }
                if let violation = prepareTransactionSteps(&nested, profile: profileID, session: session) {
                    return BrowserReply(output: "", problem: violation)
                }
                if unsupportedUpload(in: nested, profileID: profileID) {
                    return BrowserUpload.unsupported
                }
                dict["steps"] = .array(nested)
                tasks[index] = .object(dict)
            }
        }
        var rpcParams: [String: JSONValue] = ["tasks": .array(tasks), "nameTag": .string(nameTag)]
        if let budgetMs = BrowserCallContext.remainingBudgetMs {
            rpcParams["budgetMs"] = .number(Double(budgetMs))
        }
        switch await sendRPC(to: profileID, method: "tabs.parallel", params: .object(rpcParams)) {
        case .failure(let problem):
            return BrowserReply(output: "", problem: problem)
        case .success(let value):
            return parallelReply(value)
        }
    }

    // A script receives only the Problem when a call fails. Give it enough
    // information to inspect unfinished work without replaying completed tabs.
    func parallelReply(_ value: JSONValue) -> BrowserReply {
        let output = renderJSON(value)
        if boolField(value, "ok") { return BrowserReply(output: output, data: value) }
        var detail = "Some tabs did not finish."
        var type = ProblemType.outcomeUnknown
        if case .array(let results) = value["results"] {
            let failed = results.filter { !boolField($0, "ok") }
            let completed = results.count - failed.count
            detail += " Completed \(completed) of \(results.count)."
            if failed.contains(where: { $0["errorName"] == .string("UnsavedChangesError") }) {
                type = .appChanged
            }
            for result in failed.prefix(8) {
                guard let tab = intField(result, "tabId") else { continue }
                let reason =
                    switch result["errorName"]?.stringValue {
                    case "UnsavedChangesError": "may have unsaved changes"
                    case "UploadReceiptUnconfirmedError": "has no verified new upload receipt"
                    case "UploadUnconfirmedError": "has an unconfirmed file selection"
                    case "AbortError": "changed hands"
                    default: "did not finish"
                    }
                detail += " Tab \(tab) \(reason)."
            }
        }
        detail += " Leave these tabs open and inspect them. Do not repeat the batch."
        return BrowserReply(output: output, problem: Problem(type, detail: detail, effect: .partial), data: value)
    }
}
