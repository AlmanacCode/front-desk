// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

extension Call {
    /// One action: find its target, then deliver it and wait for the app to settle. Returns what
    /// Recently says it did.
    func act(
        _ command: Command, line: Int?, _ run: inout Progress, keyboardTarget: ElementID? = nil
    ) async throws -> RecentStep? {
        try refusePasswordField(command, keyboardTarget: keyboardTarget, run)
        switch command {
        case .click(.element(let id), let click):
            let (focus, node) = try await target(id, line: line, &run, for: .element(id, writes: false))
            if ["AXPopUpButton", "AXMenuButton"].contains(node.element.role), let window = focus.window,
                await mac.keyboard.reachesRemotePanel(focus.app.pid, window.number)
            {
                throw CallError.needsFront(app: focus.app.name, line: line)
            }
            try await observing(
                focus, &run, line: line, effect: .click,
                input: .click(id, click))
            return .clicked(label: Self.label(node.element), button: click.button, count: click.count)
        case .click(.point(let point), let click):
            try await observing(
                try await current(&run, for: .point), &run, effect: .click, input: .direct(.clickPoint(point, click)))
            return .clicked(label: nil, button: click.button, count: click.count)
        case .set(let id, let text):
            try mac.macState().checkTyping(line: line)
            let (focus, node) = try await target(id, line: line, &run, for: .element(id, writes: true))
            if node.element.settable == false { throw CallError.elementNotSettable(id: id, text: node.text) }
            try await deliver(.setValue(try locator(node, id), text), focus, &run, settable: id)
            return .set(label: Self.label(node.element), value: text)
        case .type(let text):
            try mac.macState().checkTyping(line: line)
            if let id = keyboardTarget {
                let (focus, _) = try await target(id, line: line, &run, for: .element(id, writes: true))
                try await observing(
                    focus, &run, line: line, effect: .text(text, target: id),
                    input: .typeAt(id, text))
            } else {
                try await observing(
                    try await current(&run, for: .keyboard), &run, effect: .text(text), input: .direct(.type(text)))
            }
            return .typed(text)
        case .paste(let text):
            try mac.macState().checkTyping(line: line)
            try await paste(text, try await current(&run, for: .keyboard), &run)
            return .pasted(text)
        case .key(let chords):
            try mac.macState().checkTyping(line: line)
            if let id = keyboardTarget {
                for chord in chords {
                    let (focus, node) = try await target(id, line: line, &run, for: .element(id, writes: true))
                    try await deliver(.keyAt(try locator(node, id), chord), focus, &run)
                }
            } else {
                let focus = try await current(&run, for: .keyboard)
                for chord in chords {
                    try await deliver(.key(chord), focus, &run)
                }
            }
            return .pressed(chords.map(\.description).joined(separator: " "))
        case .scroll(.element(let id), let direction, let pages):
            let (focus, node) = try await target(id, line: line, &run, for: .element(id, writes: false))
            try await deliver(
                .scroll(.element(try locator(node, id)), direction, pages: pages), focus, &run)
            return .scrolled(direction)
        case .scroll(.point(let point), let direction, let pages):
            try await deliver(
                .scroll(.point(point), direction, pages: pages), try await current(&run, for: .point), &run)
            return .scrolled(direction)
        case .drag(let from, let to):
            let focus = try await current(&run, for: .point)
            try await checkDragSurface(focus)
            try await deliver(.drag(from: from, to: to), focus, &run)
            return .dragged
        case .select(let id, let text, let selection):
            let (focus, node) = try await target(id, line: line, &run, for: .element(id, writes: false))
            do {
                try await deliver(.select(try locator(node, id), text: text, selection), focus, &run)
            } catch EngineError.refused(.textNotFound) {
                throw CallError.textNotFound(id: id, text: text)
            } catch EngineError.refused(.textAmbiguous(let count)) {
                throw CallError.textAmbiguous(id: id, text: text, count: count)
            }
            return .selected(text)
        case .action(let id, let name):
            let (focus, node) = try await target(id, line: line, &run, for: .element(id, writes: false))
            guard let action = ElementText.action(named: name, on: node.element) else {
                throw CallError.actionNotFound(
                    id: id, name: name, available: ElementText.secondaryActions(node.element))
            }
            try await deliver(.press(try locator(node, id), action: action), focus, &run)
            return .chose(action: name, label: Self.label(node.element))
        case .menu(let path):
            let focus = try await current(&run, for: .menu)
            do {
                try await deliver(.menu(path), focus, &run)
            } catch EngineError.refused(.menuUnavailable) {
                throw CallError.menuNotFound(app: focus.app.name, path: path)
            }
            return .menu(path)
        case .app, .apps, .window, .state, .find, .screenshot, .wait, .ask:
            return nil
        }
    }

    /// What the user knows an element by: its title, else its description, else its role.
    private static func label(_ element: Element) -> String? {
        [element.title, element.description, element.placeholder, element.roleDescription]
            .compactMap { $0 }.first { !$0.isEmpty }
    }

    /// The element an ID names, in its window's newest revision. Using it makes its app the current
    /// one, and takes the app for the session. When the app changed since the agent's last output,
    /// the window is read again first and the element comes from that read.
    private func target(
        _ id: ElementID, line: Int?, _ run: inout Progress, for kind: InputKind
    ) async throws -> (SessionState.Focus, Revision.Rendered) {
        guard id.rawValue < run.state.ids.nextValue else { throw CallError.elementUnknown(id: id) }
        guard let (window, _) = run.state.element(id) else {
            // IDs keep counting across restarts, so an earlier host's ID is below the next one
            // but was never issued in this record.
            guard let window = run.state.issuedIn[id] else { throw CallError.elementForgotten(id: id, line: line) }
            let app = run.state.revisions[window]?.appName ?? run.state.current?.app.name ?? "the app"
            throw CallError.elementGone(id: id, app: app, line: line)
        }
        let app =
            run.state.apps[window.pid]
            ?? App(pid: window.pid, name: run.state.revisions[window]?.appName ?? "the app")
        try await sessions.acquire(app, for: session, agent: agent, at: clock.now())
        let focus = SessionState.Focus(app: app, window: window)
        if run.state.lastFocus[app.pid]?.window != window { run.windowsBefore[app.pid] = nil }
        run.state.current = focus
        try await clearToAct(focus, &run, for: kind)
        guard let (_, fresh) = run.state.element(id) else {
            throw CallError.elementGone(id: id, app: app.name, line: line)
        }
        return (focus, fresh)
    }

    private func locator(_ node: Revision.Rendered?, _ id: ElementID) throws -> ElementLocator {
        guard let node, let locator = node.element.locator else {
            throw CallError.elementInert(id: id, text: node?.text ?? "this element")
        }
        return locator
    }

    /// The app and window used last, held for the session, once the input may go there.
    private func current(_ run: inout Progress, for kind: InputKind) async throws -> SessionState.Focus {
        let focus = try currentFocus(run)
        try await sessions.acquire(focus.app, for: session, agent: agent, at: clock.now())
        try await clearToAct(focus, &run, for: kind)
        return focus
    }

    /// Chrome can turn window-addressed drags into clicks. Only its native windows can take them.
    private func checkDragSurface(_ focus: SessionState.Focus) async throws {
        if focus.app.isGoogleChrome, let window = focus.window, window.pid == focus.app.pid,
            await mac.browserSurface(window) != .native
        {
            throw CallError.browserDragUnavailable
        }
    }

    private enum ExpectedEffect {
        case click
        case text(String, target: ElementID? = nil)
    }

    private enum ObservedInput {
        case click(ElementID, Click)
        case typeAt(ElementID, String)
        case direct(EngineInput)
    }

    private enum ClickEvidence: Equatable {
        case receipt
        case change
        case navigation
        case menuBarItem(ElementID, page: ElementID)
        case menuItem(ElementID, page: ElementID)
    }

    /// Accessibility accepting an action can mean only that it was delivered. Check around
    /// dispatch, with a fresh baseline so updates during the agent's thinking gap cannot count.
    private func observing(
        _ focus: SessionState.Focus, _ run: inout Progress, line: Int? = nil,
        effect: ExpectedEffect, input: ObservedInput
    ) async throws {
        let window = try focus.openWindow()
        try await clearToAct(focus, &run, for: nil)
        // A modified point click cannot be delivered in the background. It needs the ordinary
        // target and visibility checks, but no tree to identify a control or compare an effect.
        if case .direct(let action) = input, action.needsFront {
            return try await deliver(action, focus, &run, yielded: true)
        }
        let before: Revision
        if let fresh = run.freshRead, fresh.window == window {
            before = fresh
        } else {
            before = try await read(window, app: focus.app, &run)
        }
        run.freshRead = nil
        noteChangesByTheApp(before, focus, &run)
        let action: EngineInput
        let evidence: ClickEvidence
        var sheetsMenu: SheetsMenu?
        switch input {
        case .click(let id, let click):
            let path = Self.path(to: id, in: before)
            guard let node = path.first else {
                throw CallError.elementGone(id: id, app: focus.app.name, line: line)
            }
            action = .clickElement(try locator(node, id), click)
            if action.needsFront { return try await deliver(action, focus, &run) }
            evidence = Self.clickEvidence(path, button: click.button)
            switch evidence {
            case .menuBarItem(let item, let page):
                sheetsMenu = SheetsMenu.route(
                    for: path.first(where: { $0.id == item })?.element, page: page, inPopup: false, in: before,
                    app: focus.app, click: click)
            case .menuItem(let item, let page):
                sheetsMenu = SheetsMenu.route(
                    for: path.first(where: { $0.id == item })?.element, page: page, inPopup: true, in: before,
                    app: focus.app, click: click)
            default: break
            }
        case .typeAt(let id, let text):
            guard let node = before.element(id) else {
                throw CallError.elementGone(id: id, app: focus.app.name, line: line)
            }
            action = .typeAt(try locator(node, id), text)
            evidence = .receipt
        case .direct(let direct):
            action = direct
            if case .clickPoint = direct,
                before.firstElement(where: { $0.element.role == "AXWebArea" }) != nil
            {
                evidence = .change
            } else {
                evidence = .receipt
            }
        }
        if sheetsMenu != nil, !SheetsMenu.isSpreadsheet(await mac.browserSurface(window).url) { sheetsMenu = nil }
        let readsNavigation = evidence == .navigation
        // Navigation is confirmed by its destination. Reading the old selection adds an AX round trip
        // without contributing to that decision.
        let focusedBefore: FocusReading
        var recipient: TextRecipient?
        if case .text(_, let target) = effect {
            recipient = TextRecipient(in: before, target: target, focus: .none)
            if recipient == nil {
                recipient = TextRecipient(in: before, target: target, focus: await mac.focus(window))
            }
            focusedBefore = .none
        } else {
            switch evidence {
            case .navigation, .menuBarItem: focusedBefore = .none
            default: focusedBefore = sheetsMenu == nil ? await mac.focus(window) : .none
            }
        }
        let sentAt = clock.now()
        do {
            try await deliver(action, focus, &run, sheetsMenu: sheetsMenu)
            if evidence == .receipt { return }
        } catch EngineError.verifyOpenedWindow(let pid, let number) {
            return try await verifyOpenedWindow(pid, number, after: sentAt, focus: focus, &run)
        } catch EngineError.effectUnverified {
            // The transport replied and the keyboard check passed. Never resend this input.
        }

        run.acted = true
        var confirmed = false
        var lastExactRead: ContinuousClock.Instant?
        defer { if !confirmed { run.state.current = focus } }
        // A web view can go quiet before its new title or URL reaches Accessibility.
        // One more observation can confirm navigation; the input is already spent.
        for _ in 0..<(readsNavigation ? 2 : 1) {
            let observingAt = clock.now()
            var after: Revision?
            let shown: SessionState.Focus
            do {
                if let sheetsMenu {
                    (shown, after) = try await observe(sheetsMenu, since: before, focus: focus, &run)
                } else {
                    (shown, after) = try await look(&run, exactWindow: false)
                }
                // Text in a newly opened sibling cannot confirm what reached the original field.
                if case .text = effect, after?.window != window {
                    run.state.current = focus
                    (_, after) = try await look(&run, exactWindow: true)
                }
            } catch {
                if await stoppedMeanwhile(error) { throw SessionError.stopped }
                throw EngineError.deliveryUnconfirmed
            }
            let focusedAfter = if let after { await mac.focus(after.window) } else { FocusReading.none }
            if lastUserInput(focus).map({ $0.at >= sentAt }) == true { throw EngineError.deliveryUnconfirmed }
            if sheetsMenu?.showsResult(after, since: before)
                ?? Self.confirms(
                    effect, recipient: recipient, evidence: evidence, before: before, after: after,
                    focusedBefore: focusedBefore, focusedAfter: focusedAfter)
            {
                confirmed = true
                run.state.current = shown
                if shown.window == after?.window {
                    run.finalObservation = (observingAt, focusedAfter)
                }
                return
            }
            lastExactRead = after?.window == window ? observingAt : nil
            if deadline.remaining <= Timing.lineReserve { break }
        }
        if sheetsMenu != nil {
            run.notes.append(
                "Sheets did not keep the requested menu or dialog open. Use a browser tool targeting this tab.")
        } else if readsNavigation {
            run.notes.append("The window did not show a new destination.")
        } else {
            run.notes.append("The window did not show a change that confirms the action.")
        }
        if let lastExactRead {
            run.finalObservation = (lastExactRead, .none)
        }
        throw EngineError.deliveryUnconfirmed
    }

    /// Resolve the current target and its ancestors together, from the same revision.
    private static func path(to id: ElementID, in revision: Revision) -> [Revision.Rendered] {
        var path: [Revision.Rendered] = []
        func find(_ nodes: [Revision.Rendered]) -> Bool {
            for node in nodes {
                if node.id == id || find(node.children) {
                    path.append(node)
                    return true
                }
            }
            return false
        }
        _ = find(revision.roots)
        return path
    }

    /// Web content can ignore a delivered click. For a navigation target,
    /// selection can also change while the main view stays on the same page.
    private static func clickEvidence(_ path: [Revision.Rendered], button: Click.Button) -> ClickEvidence {
        var inNavigation = false
        var inMenu = button == .right
        var item: ElementID?
        var inMenuBar = false
        var insidePopup = false
        for node in path {
            let current = node.id
            switch node.element.role {
            case "AXWebArea":
                if button == .left, inMenuBar, !insidePopup, let item { return .menuBarItem(item, page: current) }
                if button == .left, insidePopup, let item { return .menuItem(item, page: current) }
                return inNavigation && !inMenu ? .navigation : .change
            case "AXRow", "AXLink", "AXTab": inNavigation = true
            case "AXMenu":
                insidePopup = true
                inMenu = true
            case "AXMenuItem", "AXMenuBarItem":
                item = current
                inMenu = true
            case "AXMenuBar": inMenuBar = true
            case "AXMenuButton", "AXPopUpButton": inMenu = true
            default: break
            }
        }
        return .receipt
    }

    private static func confirms(
        _ effect: ExpectedEffect, recipient: TextRecipient?, evidence: ClickEvidence, before: Revision,
        after: Revision?,
        focusedBefore: FocusReading, focusedAfter: FocusReading
    ) -> Bool {
        switch effect {
        case .text(let text, _):
            guard let after, after.window == before.window, after.lineage == before.lineage else { return false }
            return recipient?.confirms(text, in: after, focus: focusedAfter) == true
        case .click:
            guard let after else { return true }
            if before.window != after.window || before.window.title != after.window.title { return true }
            // A shorter or longer partial walk can change the tree even when the page did nothing.
            guard before.complete, after.complete else {
                return evidence == .receipt
                    && StateText.focusedValueChanged(
                        from: focusedBefore, in: before, to: focusedAfter, in: after)
            }
            func urlsChanged() -> Bool { before.addresses != after.addresses }
            if evidence == .navigation { return urlsChanged() }
            if case .menuBarItem(let opener, _) = evidence {
                if let was = before.element(opener)?.element.expanded,
                    let now = after.element(opener)?.element.expanded, was != now
                {
                    return true
                }
                // Chromium can focus the page's menu bar and immediately blur it. Neither
                // focus nor selected styling means the menu actually opened.
                return before.pageMenuEntries != after.pageMenuEntries || urlsChanged()
            }
            if !before.hasSameContent(as: after) {
                return true
            }
            return StateText.focusChanged(
                from: focusedBefore, in: before, to: focusedAfter, in: after, includingSelection: evidence == .receipt)
                || urlsChanged()
        }
    }

    /// Waits for the user if they are using the app, shows the agent cursor if it is not showing,
    /// sends the input (the cursor glides to its target first), and waits for the app to settle so
    /// the next read sees the effect. The input goes to the app where it is: Front Desk never
    /// brings an app forward, so one the app takes only in front is refused with `needs_front`.
    private func deliver(
        _ input: EngineInput, _ focus: SessionState.Focus, _ run: inout Progress,
        settable: ElementID? = nil, yielded: Bool = false, sheetsMenu: SheetsMenu? = nil
    ) async throws {
        // An app with no window open takes only what its menu bar takes.
        var started = clock.now()
        if focus.window == nil, !input.reachesAppWithoutWindow { throw CallError.windowNotOpen(app: focus.app.name) }
        // A hidden app is never shown for an agent: only what Accessibility does in place runs.
        if !input.reachesHiddenApp, await mac.isHidden(focus.app.pid) {
            throw CallError.appHidden(app: focus.app.name, line: nil)
        }
        // AppKit drops input to the other windows of an app running a modal dialog (a click only
        // beeps), and the effect check could then only say "may have run". Its menus are the
        // app's own to refuse.
        if let window = focus.window, !input.reachesAppWithoutWindow,
            let dialog = await mac.modalWindow(focus.app.pid), dialog != window.number
        {
            throw CallError.behindDialog(app: focus.app.name, line: nil)
        }
        // A strip window is drawn as a thumbnail elsewhere than its frame, and a window on another
        // desktop is not drawn at all: a point in its picture lands elsewhere (mouse down and up
        // were measured at different places), so it is refused, never sent and hoped for.
        if input.isPixel, let window = focus.window, let why = await mac.pointsMiss(window) {
            throw CallError.pointsMiss(app: focus.app.name, why: why)
        }
        try await checkTarget(focus)
        if !yielded { try await clearToAct(focus, &run, for: nil) }
        if input.needsFront { throw EngineError.refused(.needsForeground) }
        await sessions.workingIn(session, focus: focus)
        let tag = await label(&run)
        run.trace.add("checks", since: started, now: clock.now())
        started = clock.now()
        if !run.state.cursorShown {
            do {
                try await engine.startCursor(nameTag: tag, deadline: engineDeadline)
                run.state.cursorShown = true
            } catch {
                // The cursor is for the user to watch; the action does not depend on it.
                Log.engine.error("The agent cursor did not start: \(String(describing: error), privacy: .private)")
            }
        }
        run.trace.add("cursor", since: started, now: clock.now())
        started = clock.now()
        let pid = focus.app.pid
        // A look's read shows the window before this input, never after it.
        run.freshRead = nil
        let importing = sheetsMenu?.staysOnPage == false
        if importing || (sheetsMenu == nil && run.windowsBefore[pid] == nil) {
            let numbers = try await AppFinder(engine: engine, mac: mac).windowNumbers(of: pid, deadline: engineDeadline)
            if importing { run.windowsBeforeImport = numbers }
            if run.windowsBefore[pid] == nil { run.windowsBefore[pid] = numbers }
        }
        run.trace.add("windows-before", since: started, now: clock.now())
        started = clock.now()
        guard connected() else { throw CallError.callerLeft }
        var siblings: Set<Int> = []
        if let window = focus.window, window.pid == pid, let known = run.windowsBefore[pid],
            known.contains(window.number)
        {
            switch input {
            case .clickElement, .clickPoint: siblings = known.subtracting([window.number])
            default: break
            }
        }
        let settle = try await mac.watchSettle(focus.destination, siblings, deadline)
        run.trace.add("settle-watch", since: started, now: clock.now())
        var unverified: EngineError?
        try await keepingKeyboard(focus, &run) { run in
            do {
                let sending = clock.now()
                defer { run.trace.add("input", since: sending, now: clock.now()) }
                try await send(input, focus, nameTag: tag, run, sheetsMenu: sheetsMenu)
            } catch let error as EngineError where error.needsObservation {
                unverified = error
            } catch EngineError.refused(.notSettable) where settable != nil {
                let id = settable ?? ElementID(0)
                throw CallError.elementNotSettable(
                    id: id, text: run.state.element(id)?.element.text ?? "this element")
            } catch EngineError.refused(.elementGone) {
                let id = focus.window.flatMap { Self.elementID(of: input, in: run.state, window: $0) }
                throw CallError.elementGone(id: id ?? ElementID(0), app: focus.app.name, line: nil)
            } catch EngineError.refused(.elementCovered) {
                let id = focus.window.flatMap { Self.elementID(of: input, in: run.state, window: $0) }
                throw CallError.elementCovered(
                    id: id ?? ElementID(0), app: focus.app.name,
                    sheet: Self.sheetName(in: focus.window.flatMap { run.state.revisions[$0] }),
                    line: nil)
            }
            let settling = clock.now()
            await settle.wait(deadline)
            run.trace.add("settle", since: settling, now: clock.now())
        }
        if let unverified { throw unverified }
    }

    /// The input in the background. Never in front: the person's front app, its windows and their
    /// keyboard stay theirs (D28), so an input only the front takes is refused before anything is
    /// sent, and the agent asks the person or finds another way.
    private func send(
        _ input: EngineInput, _ focus: SessionState.Focus, nameTag: String, _ run: Progress,
        sheetsMenu: SheetsMenu?
    ) async throws {
        try await checkTarget(focus)
        if sheetsMenu != nil, await mac.isHidden(focus.app.pid) {
            throw CallError.appHidden(app: focus.app.name, line: nil)
        }
        if await keysNeedFront(input, focus, run) { throw EngineError.refused(.needsForeground) }
        if let sheetsMenu, let window = focus.window {
            guard SheetsMenu.isSpreadsheet(await mac.browserSurface(window).url) else {
                throw SessionError.appChanged(app: focus.app.name, why: .navigated(byPerson: false))
            }
            if let titles = sheetsMenu.fileItemTitles, !(await mac.fileMenuIsReady(window, titles)) {
                throw SessionError.appChanged(app: focus.app.name, why: .focusMoved(byPerson: false))
            }
        }
        // The browser can replace a native surface while the user finishes typing or the cursor starts.
        if case .drag = input { try await checkDragSurface(focus) }
        guard await sessions.admits(session, agent: agent, at: clock.now()) else { throw SessionError.stopped }
        guard deadline.remaining > .zero else { throw EngineError.appUnavailable }
        let macState = mac.macState()
        try macState.checkScreen()
        if input.writesTextOrKeys { try macState.checkTyping() }
        try checkForNewUserInput(focus, run)
        guard connected() else { throw CallError.callerLeft }
        do {
            try await engine.perform(
                input, to: focus.destination, nameTag: nameTag, deadline: engineDeadline, connected: connected)
        } catch .refused(.needsForeground) {
            // A hidden app would have to be shown first, which is the person's alone: say that.
            if await mac.isHidden(focus.app.pid) { throw CallError.appHidden(app: focus.app.name, line: nil) }
            throw EngineError.refused(.needsForeground)
        }
    }

    /// Puts the text in exactly. In the background it is inserted at the caret by Accessibility,
    /// so the person's clipboard is never touched: their copy and paste, and any tool that pastes
    /// for them (dictation apps borrow the clipboard the same way), stay theirs.
    ///
    /// An app that takes no such insert gets one line of text typed as keys, in the background.
    /// Text with line breaks or tabs is not typed: Return or Tab could send a message or leave the
    /// field, so it is refused with `needs_front`.
    private func paste(_ text: String, _ focus: SessionState.Focus, _ run: inout Progress) async throws {
        try await checkTarget(focus)
        try await clearToAct(focus, &run, for: nil)
        do {
            return try await deliver(.insert(text), focus, &run, yielded: true)
        } catch EngineError.refused(.needsForeground) {
            // Nothing was inserted: the app takes no Accessibility insert there.
        }
        guard !text.unicodeScalars.contains(where: { "\n\r\t".unicodeScalars.contains($0) }) else {
            throw EngineError.refused(.needsForeground)
        }
        try await observing(focus, &run, effect: .text(text), input: .direct(.type(text)))
    }

    /// The name of the sheet a window shows, when it has one, for an `element_covered` detail. The
    /// revision may predate the sheet: then it is just "a sheet".
    private static func sheetName(in revision: Revision?) -> String? {
        guard let revision else { return nil }
        guard let sheet = revision.firstElement(where: { $0.element.role == "AXSheet" })?.element else { return nil }
        return [sheet.title, sheet.description].compactMap { $0 }.first { !$0.isEmpty }
    }

    /// The element an input aimed at, for an `element_gone` detail.
    private static func elementID(of input: EngineInput, in state: SessionState, window: Window) -> ElementID? {
        let locator: ElementLocator? =
            switch input {
            case .press(let locator, _), .clickElement(let locator, _), .setValue(let locator, _),
                .typeAt(let locator, _), .keyAt(let locator, _),
                .select(let locator, _, _), .scroll(.element(let locator), _, _):
                locator
            default: nil
            }
        guard let locator, let revision = state.revisions[window] else { return nil }
        return revision.firstElement { $0.element.locator == locator }?.id
    }
}
