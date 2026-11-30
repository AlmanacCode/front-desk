// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// Why a line of a call did not run, for the apps, windows and elements it names. Each case is one
/// Problem type; the details tell the agent whether anything ran and what to do next. `line` is
/// the 1-based batch line, absent for a single command.
public enum CallError: Error, Sendable, Equatable {
    case screenAccessOff
    case screenshotContextMissing
    case screenshotTitleRedacted
    case appNotFound(name: String)
    case appPathNotFound(String)
    case appNeedsOpen(App)
    case appAmbiguous(name: String, choices: [String])
    case appNotChosen
    case appQuit(app: String)
    case windowNotOpen(app: String)
    case windowNotFound(app: String, title: String, titles: [String])
    case elementGone(id: ElementID, app: String, line: Int?)
    /// The ID was shown before Front Desk restarted, or before the conversation's record was
    /// dropped after a long quiet spell: which window it named is no longer known.
    case elementForgotten(id: ElementID, line: Int?)
    /// A sheet attached to the element's window covers it. `sheet` is the sheet's name, when it has one.
    case elementCovered(id: ElementID, app: String, sheet: String?, line: Int?)
    case elementUnknown(id: ElementID)
    case elementNotSettable(id: ElementID, text: String)
    /// The app shows an app-modal dialog: its other windows take no input until it is answered.
    case behindDialog(app: String, line: Int?)
    /// A line with nothing to act on: text or an image the app shows but does not let anyone press.
    case elementInert(id: ElementID, text: String)
    case actionNotFound(id: ElementID, name: String, available: [String])
    case textNotFound(id: ElementID, text: String)
    case textAmbiguous(id: ElementID, text: String, count: Int)
    case menuNotFound(app: String, path: [String])
    /// `menu <id> > …`: the menu the element opened has no such item. `path` is what was chosen
    /// before it, `items` what the menu offered.
    case menuItemMissing(app: String, opener: ElementID, path: [String], item: String, items: [String])
    /// The input works only with its app in front, which Front Desk never does (D28).
    case needsFront(app: String, line: Int?)
    /// The app is not running and brings itself to the front when it opens, so Front Desk did not
    /// open it: opening it would take the person's front.
    case opensInFront(app: String)
    /// Pixel input to a window whose screenshot points do not reach it where it is drawn.
    case pointsMiss(app: String, why: PointsMiss)
    /// The app is hidden (⌘H, or opened hidden) or the window minimised, and the input would have
    /// to show it. Only the user shows it.
    case appHidden(app: String, line: Int?)
    case deadlineReached(shell: AgentShell, ran: Int, total: Int)
    /// A key or text input to an app with no window open: in the background it reaches an app
    /// only through a window. Its menu bar still takes menu items.
    case inputNeedsWindow(app: String)
    /// The input reached the app, but the read that shows its effect got no answer.
    case unreadAfterInput(app: String)
    /// `wait` or `ask` in a batch, from a client that skipped the CLI's own check.
    case standsAlone(verb: String)
    /// `open`: Front Desk's Chrome extension is not connected (not added, Chrome not running, or
    /// turned off), so nothing was asked of Chrome.
    case chromeExtensionMissing
    /// `open`: Chrome refused to make the window, for this reason.
    case pageRefused(reason: String)
    /// `open`: Chrome took the order but did not answer, so the window may exist.
    case pageUnanswered
    /// `open`: Chrome made the window but it did not appear where Front Desk reads windows.
    case pageWindowMissing

    public var problem: Problem {
        switch self {
        case .chromeExtensionMissing:
            Problem(
                .browserExtensionMissing,
                detail: "Front Desk's Chrome extension is not connected, so no page opened. Ask the user to add the "
                    + "Front Desk extension to Chrome and keep Chrome open, or to open the page themselves.")
        case .pageRefused(let reason):
            Problem(
                .invalidCommand,
                detail: "Chrome did not open the page (\(reason)), so nothing opened. Check the address and run "
                    + "`computer open` again.")
        case .pageUnanswered:
            Problem(
                .outcomeUnknown,
                detail:
                    "Chrome did not say whether it opened the page, so it may have. Run `computer app Google Chrome` "
                    + "and look for the window before opening the page again.",
                effect: .unknown)
        case .pageWindowMissing:
            Problem(
                .windowNotVisible,
                detail: "Chrome opened the page in a new window, but the window did not appear yet. Run "
                    + "`computer app Google Chrome` and choose the window with `computer window <title>`.",
                effect: .applied)
        case .standsAlone(let verb):
            Problem(
                .invalidCommand,
                detail: "`\(verb)` can't be a line in a batch, so nothing ran. Run `computer \(verb)` on its own.")
        case .screenAccessOff: .screenAccessOff
        case .screenshotContextMissing:
            Problem(
                .screenshotContextMissing,
                detail: "Front Desk has no current screenshot for this window, so the point was not sent. "
                    + "Take a new screenshot and use its coordinates.")
        case .screenshotTitleRedacted:
            Problem(
                .screenshotTitleRedacted,
                detail: "This window title contains a possible secret. Use the window's text and element actions.")
        case .appNotFound(let name):
            Problem(
                .appNotFound,
                detail:
                    "No app named “\(PrivateText.redact(name))” is installed, so nothing ran. Run `computer apps` and use a name "
                    + "from that list.")
        case .appPathNotFound(let path):
            Problem(
                .appNotFound,
                detail: "There is no runnable app at “\(path)”. Use the full path to an existing .app bundle.")
        case .appNeedsOpen(let app):
            Problem(
                .appNeedsOpen,
                detail: "macOS may ask for approval the first time “\(app.name)” opens. Ask the user to open it once.",
                context: app.bundleID.map { ["bundle_id": .string($0)] } ?? [:])
        case .appAmbiguous(let name, let choices):
            Problem(
                .appAmbiguous,
                detail:
                    "Several apps are named “\(PrivateText.redact(name))”, so nothing ran. Use one of these instead: "
                    + choices.joined(separator: ", ") + ".")
        case .appNotChosen:
            Problem(.appNotChosen, detail: "No app is chosen yet, so nothing ran. Run `computer app <name>` first.")
        case .appQuit(let app):
            Problem(
                .appQuit,
                detail: "\(app) quit, so nothing ran. Run `computer app \(app)` to open it again if you still need it.")
        case .inputNeedsWindow(let app):
            Problem(
                .windowNotOpen,
                detail: "\(app) has no window open, and that input needs one, so nothing ran. Choose the item from "
                    + "its menu bar instead, such as `computer menu File > New` (it may be New Window or New "
                    + "Document), then act in the window it opens.")
        case .unreadAfterInput(let app):
            Problem(
                .appNotResponding,
                detail: "Your input reached \(app), but \(app) did not answer the read after it, so its state is not "
                    + "shown. Run `computer state` when it responds, and check it before you repeat the input.",
                effect: .applied, category: .unavailable)
        case .windowNotOpen(let app):
            Problem(
                .windowNotOpen,
                detail: "\(app) has no open window, so nothing ran. Open one with `computer menu File > New` (it may "
                    + "be New Window or New Document), then act in it.")
        case .windowNotFound(let app, let title, let titles):
            Problem(
                .windowNotFound,
                detail: "\(app) has no window titled “\(PrivateText.redact(title))”, so nothing ran. "
                    + (titles.isEmpty
                        ? "It has no other windows."
                        : "Its windows are " + titles.map { "“\(PrivateText.redact($0))”" }.joined(separator: ", ")
                            + "."))
        case .elementGone(let id, let app, let line):
            Problem(
                .elementGone,
                detail: "Element \(id) no longer exists in \(app), so \(Self.what(line)) did not run. Find what you "
                    + "need in the state below.")
        case .elementForgotten(let id, let line):
            Problem(
                .elementGone,
                detail: "Element \(id) comes from an output Front Desk no longer has (it restarted, or this "
                    + "conversation was quiet for over half an hour), so \(Self.what(line)) did not run. Run "
                    + "`computer app <name>` and use the new IDs.")
        case .behindDialog(let app, let line):
            Problem(
                .elementCovered,
                detail: "\(app) shows a dialog that blocks its other windows, so \(Self.what(line)) did not run. "
                    + "Answer the dialog first; its elements are in the state below.")
        case .elementCovered(let id, let app, let sheet, let line):
            Problem(
                .elementCovered,
                detail: "Element \(id) is behind \(sheet.map { "the sheet “\($0)”" } ?? "a sheet") in \(app), so "
                    + "\(Self.what(line)) did not run. Deal with the sheet first; its elements are in the state below.")
        case .elementUnknown(let id):
            Problem(
                .elementUnknown,
                detail: "There is no element \(id) in this conversation, so nothing ran. Use an ID from your latest "
                    + "output.")
        case .elementNotSettable(let id, let text):
            Problem(
                .elementNotSettable,
                detail: "Element \(id) (\(text)) cannot take a value, so nothing ran. Click it, or use `type` on a "
                    + "text element.")
        case .elementInert(let id, let text):
            Problem(
                .actionNotFound,
                detail: "Element \(id) (\(text)) only shows something and takes no action, so nothing ran. Use the "
                    + "element that contains it, or click its position in a screenshot.")
        case .actionNotFound(let id, let name, let available):
            Problem(
                .actionNotFound,
                detail: "Element \(id) has no action “\(PrivateText.redact(name))”, so nothing ran. "
                    + (available.isEmpty
                        ? "It has no secondary actions; click it instead."
                        : "Use one listed after “Secondary Actions:” on its line: "
                            + available.joined(separator: ", ") + "."))
        case .textNotFound(let id, let text):
            Problem(
                .textNotFound,
                detail:
                    "“\(text)” is not in element \(id), so nothing was selected. Check its Value for the exact text.")
        case .textAmbiguous(let id, let text, let count):
            Problem(
                .textNotFound,
                detail: "“\(text)” is in element \(id) \(count) times, so nothing was selected. Add --prefix or "
                    + "--suffix with the text around the one you mean.")
        case .menuNotFound(let app, let path):
            Problem(
                .menuNotFound,
                detail: "\(app) has no menu item “\(path.joined(separator: " > "))” that can be chosen now, so nothing "
                    + "ran. Menu titles must match exactly, including “…”; check them with `computer find`, or use "
                    + "the item's shortcut with `computer key`.")
        case .menuItemMissing(let app, let opener, let path, let item, let items):
            Problem(
                .menuNotFound, detail: Self.missingItem(app: app, opener: opener, path: path, item: item, items: items),
                effect: .applied)
        case .needsFront(let app, let line):
            Problem(
                .needsFront,
                detail: "This needs \(app) in front, so \(Self.what(line)) did not run: Front Desk never brings an "
                    + "app forward. Use element IDs (click, set, select, action) or `menu` instead, or ask the user "
                    + "to bring \(app) forward or to do this step.")
        case .opensInFront(let app):
            Problem(
                .needsFront,
                detail: "\(app) brings itself to the front when it opens, so Front Desk did not open it: Front Desk "
                    + "never brings an app forward. Ask the user to open \(app), then run `computer app \(app)` again.")
        case .pointsMiss(let app, .stageStrip):
            Problem(
                .windowInStageManagerStrip,
                detail: Self.stageStripNotice + " Ask the user to click \(app) into the stage.")
        case .pointsMiss(let app, let why):
            Problem(
                .needsFront,
                detail: Self.placement(why, app: app)
                    + ", so the point was not sent. Use element IDs or ask the user to show the window.")
        case .appHidden(let app, let line):
            Problem(
                .windowNotVisible,
                detail: "\(app) is hidden or its window is minimised, so \(Self.what(line)) did not run: typing, keys, "
                    + "menus and clicks at a point would have to show it. Use element IDs (click, set, select, action), "
                    + "or ask the user to show \(app).")
        case .deadlineReached(let shell, let ran, let total):
            Problem(
                .deadlineReached,
                detail: "This shell allows about \(Self.seconds(shell)) seconds per command, so the batch stopped "
                    + "after line \(ran); lines \(ran + 1)–\(total) did not run. The state is below; send the "
                    + "remaining lines again.",
                effect: ran > 0 ? .partial : .none)
        }
    }

    static let stageStripNotice =
        "Stage Manager shows this window as a thumbnail in its strip. "
        + "Pixel, key and text input cannot reach it. Use element actions."

    private static func placement(_ why: PointsMiss, app: String) -> String {
        switch why {
        case .stageStrip: "Stage Manager shows \(app)'s window only as a small picture"
        case .notOnScreen: "\(app)'s window is outside the visible desktop"
        case .minimized: "\(app)'s window is minimised"
        case .unresolved: "Front Desk could not verify where \(app)'s window is drawn"
        }
    }

    /// What a menu an element opened offered, when it had no item with the title asked for.
    private static func missingItem(
        app: String, opener: ElementID, path: [String], item: String, items: [String]
    ) -> String {
        let opened = path.isEmpty ? "Element \(opener)" : "“\(path.map(PrivateText.redact).joined(separator: " > "))”"
        guard !items.isEmpty else {
            return "\(opened) opened no menu, so nothing was chosen. Run `computer state` to see what it did."
        }
        let offered = items.prefix(30).map { "“\(PrivateText.redact($0))”" }.joined(separator: ", ")
        return "\(opened) opened a menu in \(app) with no item “\(PrivateText.redact(item))”, so nothing was chosen. "
            + "It offered \(offered). Run `computer menu \(opener) > <item>` again with one of those titles."
    }

    private static func what(_ line: Int?) -> String {
        line.map { "line \($0)" } ?? "your command"
    }

    static func seconds(_ shell: AgentShell) -> Int {
        switch shell {
        case .codex, .other: 10
        case .claudeCode: 120
        }
    }
}
