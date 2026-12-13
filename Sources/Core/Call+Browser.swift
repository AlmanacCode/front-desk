// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

extension Call.Progress {
    /// Browser operations bypass the native command dispatcher. Include them in
    /// recovery instructions without copying URLs, form data or scripts into the log.
    public mutating func recordBrowserAction(_ action: BrowserAction, problem: Problem?) {
        guard action.acts, problem?.effect != Problem.Effect.none else { return }
        let label: String
        switch action {
        case .openTab: label = "open tab"
        case .selectTab(let id, _): label = "select tab \(id)"
        case .transaction(let id, _, _, _, _, _): label = id.map { "sequence on tab \($0)" } ?? "tab sequence"
        case .parallel: label = "parallel tabs"
        case .close(let id): label = id.map { "close tab \($0)" } ?? "close tab"
        case .goto, .reload, .forward, .back: label = "navigate"
        case .set, .type, .paste: label = "enter text"
        case .click, .clickText: label = "click"
        case .drag: label = "drag"
        case .scroll: label = "scroll"
        case .key: label = "press key"
        case .upload: label = "upload"
        default: label = "browser command"
        }
        script.actions.append(
            ScriptProgress.Action(
                line: label, app: "the browser",
                outcomeUnknown: problem?.effect == .unknown || problem?.effect == .partial))
    }
}
