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
                focus, &run, target: (id, line), effect: .click, step: Self.clicking(node.element, id: id),
                input: { .clickElement(try locator($0, id), click) })
            return .clicked(label: Self.label(node.element), button: click.button, count: click.count)
        case .click(.point(let point), let click):
            try await observing(
                try await current(&run, for: .point), &run, effect: .click,
                step: "clicking at \(Int(point.x)),\(Int(point.y))"
            ) { _ in
                .clickPoint(point, click)
            }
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
                    focus, &run, target: (id, line), effect: .text(text), step: "typing",
                    input: { .typeAt(try locator($0, id), text) })
            } else {
                try await observing(
                    try await current(&run, for: .keyboard), &run, effect: .text(text), step: "typing"
                ) { _ in
                    .type(text)
                }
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
                    if let copy = pastesCopy(chord, run) {
                        try await paste(copy, focus, &run)
                    } else {
                        do {
                            try await deliver(.key(chord), focus, &run)
                        } catch EngineError.refused(.needsForeground) where focus.window == nil {
                            // An app with no window takes only its menu bar in the background; its
                            // menu item does what the shortcut would. Never a question for the person.
                            throw CallError.inputNeedsWindow(app: focus.app.name)
                        }
                    }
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
            try await deliver(.drag(from: from, to: to), try await current(&run, for: .point), &run)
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
            if try await deliver(.press(try locator(node, id), action: action), focus, &run) == .unverified {
                run.notes.append(Self.noVisibleChange(after: "“\(ElementText.clean(name))” on \(id)"))
            }
            return .chose(action: name, label: Self.label(node.element))
        case .menu(let path):
            if let opener = Self.menuOpener(path) {
                try await choose(from: opener, path: Array(path.dropFirst()), line: line, &run)
                return .menu(path)
            }
            let focus = try await current(&run, for: .menu)
            if let copy = pastesCopy(menu: path, run) {
                try await paste(copy, focus, &run)
                return .menu(path)
            }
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

    /// "clicking “×”", for a note about the click's effect.
    static func clicking(_ element: Element, id: ElementID) -> String {
        label(element).map { "clicking “\(ElementText.clean($0))”" } ?? "clicking \(id)"
    }

    /// The note an input gets when nothing in the window shows its effect yet. It is not an error:
    /// the input was delivered, many have no visible effect (an operator key, Scroll To Visible,
    /// Raise, a checkbox read later), and the state printed with it is what the agent decides from.
    static func noVisibleChange(after step: String) -> String {
        "No visible change yet after \(step). The state below is current; decide from it before you repeat anything."
    }

    /// The element an ID names, in its window's newest revision. Using it makes its app the current
    /// one, and takes the app for the session. When the app changed since the agent's last output,
    /// the window is read again first and the element comes from that read.
    func target(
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
        run.state.current = focus
        try await clearToAct(focus, &run, for: kind)
        guard let (_, fresh) = run.state.element(id) else {
            throw CallError.elementGone(id: id, app: app.name, line: line)
        }
        return (focus, fresh)
    }

    func locator(_ node: Revision.Rendered?, _ id: ElementID) throws -> ElementLocator {
        guard let node, let locator = node.element.locator else {
            throw CallError.elementInert(id: id, text: node?.text ?? "this element")
        }
        return locator
    }

    /// The app and window used last, held for the session, once the input may go there.
    private func current(_ run: inout Progress, for kind: InputKind) async throws -> SessionState.Focus {
        if kind == .point, run.state.current == nil { throw CallError.screenshotContextMissing }
        var focus = try currentFocus(run)
        // The window used last closed without the agent seeing it (the app or a script closed
        // it). With no window left, a key or menu goes to the app's menu bar, as it would for an
        // app the agent found windowless; the closed window would only be refused.
        if kind == .keyboard || kind == .menu, let window = focus.window, mac.windowExists(window) == false,
            try await AppFinder(engine: engine, mac: mac).frontWindow(of: focus.app, deadline: engineDeadline) == nil
        {
            focus = SessionState.Focus(app: focus.app, window: nil)
            run.state.current = focus
        }
        if kind == .point { try await checkPlacement(.point, focus) }
        if kind == .keyboard || kind == .menu { try await checkPlacement(.keyboard, focus) }
        try await sessions.acquire(focus.app, for: session, agent: agent, at: clock.now())
        try await clearToAct(focus, &run, for: kind)
        return focus
    }

    private enum PlacementCheck {
        case point, keyboard
    }

    private func checkPlacement(_ kind: PlacementCheck, _ focus: SessionState.Focus) async throws {
        if let window = focus.window, let why = await mac.pointsMiss(window), kind == .point || why == .stageStrip {
            throw CallError.pointsMiss(app: focus.app.name, why: why)
        }
    }

    enum ExpectedEffect {
        case click
        case text(String)
    }

    private enum ClickEvidence {
        case receipt
        case change
        case navigation
    }

    /// Accessibility accepting an action can mean only that it was delivered. Check around
    /// dispatch, with a fresh baseline so updates during the agent's thinking gap cannot count.
    ///
    /// What the check finds is said, never turned into an error: the input was delivered, and the
    /// state printed after it is what the agent decides from. Only a delivery that may not have
    /// happened (the engine's own uncertainty, a crash, a timeout) is `outcome_unknown`.
    func observing(
        _ focus: SessionState.Focus, _ run: inout Progress, target: (id: ElementID, line: Int?)? = nil,
        effect: ExpectedEffect, step: String, input: (Revision.Rendered?) throws -> EngineInput
    ) async throws {
        let window = try focus.openWindow()
        try await clearToAct(focus, &run, for: nil)
        // A fresh focused value can confirm untargeted typing. An earlier window output
        // still needs a tree to account for app changes before this call's first input.
        let focusedText: FocusReading?
        if case .text = effect, target == nil {
            try await checkTarget(focus)
            focusedText = await readFocus(window, &run)
        } else {
            focusedText = nil
        }
        let needsChangeWitness = run.agentSaw[window] != nil && run.windowsBefore[focus.app.pid] == nil
        let before: Revision?
        if let fresh = run.freshRead, fresh.window == window {
            before = fresh
        } else if !needsChangeWitness, focusedText?.value != nil, focusedText?.focused != nil {
            before = nil
        } else {
            before = try await read(window, app: focus.app, &run)
        }
        run.freshRead = nil
        if let before { noteChangesByTheApp(before, focus, &run) }
        let node = target.flatMap { before?.element($0.id) }
        if let target, node == nil {
            throw CallError.elementGone(id: target.id, app: focus.app.name, line: target.line)
        }
        let action = try input(node)
        let evidence: ClickEvidence
        switch action {
        case .clickElement(_, let click):
            evidence =
                if let target, let before {
                    Self.clickEvidence(target.id, button: click.button, in: before)
                } else {
                    .receipt
                }
        case .clickPoint:
            // A screenshot point has no AX target in Core. Look for a change
            // if the window contains web content.
            evidence = before?.webAreas.isEmpty == false ? .change : .receipt
        default:
            evidence = .receipt
        }
        let readsNavigation = evidence == .navigation
        let focusedBefore =
            if readsNavigation { FocusReading.none } else if let focusedText { focusedText } else {
                await readFocus(window, &run)
            }
        let sentAt = clock.now()
        // The transport replied and the keyboard check passed: the input is spent. Never resend it.
        let delivery = try await deliver(action, focus, &run, yielded: true)
        if evidence == .receipt, delivery == .sent { return }

        run.acted = true
        // A web view can go quiet before its new title or URL reaches Accessibility.
        // One more observation can confirm navigation; the input is already spent.
        var last: Revision?
        for _ in 0..<(readsNavigation ? 2 : 1) {
            let observingAt = clock.now()
            let after: Revision?
            do {
                (_, after) = try await look(&run, exactWindow: false)
            } catch {
                if await stoppedMeanwhile(error) { throw SessionError.stoppedAfterRunning }
                throw CallError.unreadAfterInput(app: focus.app.name)
            }
            last = after
            let focusedAfter = if let after { await readFocus(after.window, &run) } else { FocusReading.none }
            run.finalObservation = (observingAt, focusedAfter)
            // Without a tree from before, a focused value says nothing about another window.
            if before == nil, after?.window != window { break }
            if lastUserInput(focus).map({ $0.at >= sentAt }) == true {
                run.notes.append(
                    "The person used \(ElementText.clean(focus.app.name)) right after this input, so some changes "
                        + "below may be theirs.")
                return
            }
            if Self.confirms(
                effect, evidence: evidence, before: before, after: after,
                focusedBefore: focusedBefore, focusedAfter: focusedAfter)
            {
                return
            }
            if deadline.remaining <= Timing.lineReserve { break }
        }
        run.notes.append(Self.unseenEffect(step, evidence: evidence, target: target?.id, before: before, after: last))
    }

    /// What the agent hears when the window shows no sign of the input's effect. A click on a web
    /// row that only selected it says so: the row is selected, but nothing opened.
    private static func unseenEffect(
        _ step: String, evidence: ClickEvidence, target: ElementID?, before: Revision?, after: Revision?
    ) -> String {
        if evidence == .navigation, let before, let after {
            // The row, or the row the clicked label sits in.
            let parents = Dictionary(uniqueKeysWithValues: after.lines.map { ($0.id, $0.parent) })
            var selected = false
            var current = target
            while let id = current, !selected {
                selected = after.element(id)?.element.selected == true && before.element(id)?.element.selected != true
                current = parents[id] ?? nil
            }
            if selected {
                return "Selected it after \(step), but the window did not open it: its address did not change. "
                    + "The state below is current."
            }
            if !before.lines.elementsEqual(after.lines, by: { $0.depth == $1.depth && $0.text == $1.text }) {
                return "The window changed after \(step), but it did not open a new page: its address did not change. "
                    + "The state below is current."
            }
        }
        return noVisibleChange(after: step)
    }

    private func readFocus(_ window: Window, _ run: inout Progress) async -> FocusReading {
        let started = clock.now()
        let focus = await mac.focus(window)
        run.trace.add("focus", since: started, now: clock.now())
        return focus
    }

    /// Web content can ignore a delivered click. For a navigation target,
    /// selection can also change while the main view stays on the same page.
    private static func clickEvidence(_ id: ElementID, button: Click.Button, in revision: Revision) -> ClickEvidence {
        let parents = Dictionary(uniqueKeysWithValues: revision.lines.map { ($0.id, $0.parent) })
        var target: ElementID? = id
        var inNavigation = false
        var inMenu = button == .right
        while let current = target {
            switch revision.element(current)?.element.role {
            case "AXWebArea": return inNavigation && !inMenu ? .navigation : .change
            case "AXRow", "AXLink", "AXTab": inNavigation = true
            case "AXMenu", "AXMenuItem", "AXMenuBarItem", "AXMenuButton", "AXPopUpButton": inMenu = true
            default: break
            }
            target = parents[current] ?? nil
        }
        return .receipt
    }

    private static func confirms(
        _ effect: ExpectedEffect, evidence: ClickEvidence, before: Revision?, after: Revision?,
        focusedBefore: FocusReading, focusedAfter: FocusReading
    ) -> Bool {
        switch effect {
        case .text(let text):
            let oldField = before.flatMap { Self.focusedField($0.roots) }
            let newField = after.flatMap { Self.focusedField($0.roots) }
            guard let old = focusedBefore.value ?? oldField?.value,
                let new = focusedAfter.value ?? newField?.value,
                let role = focusedBefore.focused?.role ?? oldField?.role,
                role == (focusedAfter.focused?.role ?? newField?.role)
            else { return false }
            return old != new && !text.isEmpty && new.contains(text)
        case .click:
            guard let before else { return false }
            guard let after else { return true }
            if before.window != after.window || before.window.title != after.window.title { return true }
            let urlsChanged = before.addresses != after.addresses
            if evidence == .navigation { return urlsChanged }
            let focusChanged: Bool
            if evidence == .change {
                // Background delivery can make focus readable without changing it.
                // Compare identified elements, whose frames can also move independently.
                let oldID = StateText.focusedElement(in: before, focus: focusedBefore)
                let newID = StateText.focusedElement(in: after, focus: focusedAfter)
                let valueChanged =
                    if let old = focusedBefore.value, let new = focusedAfter.value { old != new } else { false }
                focusChanged =
                    before.lineage == after.lineage && oldID != nil && newID != nil
                    && (oldID != newID || valueChanged)
            } else {
                focusChanged = focusedBefore != focusedAfter
            }
            // Compare what the agent sees, ignoring refreshed element IDs and tokens.
            return urlsChanged || focusChanged
                || !before.lines.elementsEqual(after.lines, by: { $0.depth == $1.depth && $0.text == $1.text })
        }
    }

    private static func focusedField(_ nodes: [Revision.Rendered]) -> Element? {
        for node in nodes {
            if node.element.focused,
                ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"].contains(node.element.role)
            {
                return node.element
            }
            if let child = focusedField(node.children) { return child }
        }
        return nil
    }

    /// Waits for the user if they are using the app, shows the agent cursor if it is not showing,
    /// sends the input (the cursor glides to its target first), and waits for the app to settle so
    /// the next read sees the effect. The input goes to the app where it is: Front Desk never
    /// brings an app forward, so one the app takes only in front is refused with `needs_front`.
    @discardableResult
    func deliver(
        _ input: EngineInput, _ focus: SessionState.Focus, _ run: inout Progress,
        settable: ElementID? = nil, yielded: Bool = false
    ) async throws -> Delivery {
        // An app with no window open takes only what its menu bar takes.
        var started = clock.now()
        if focus.window == nil, !input.reachesAppWithoutWindow { throw CallError.windowNotOpen(app: focus.app.name) }
        if focus.window == nil { run.windowlessInput.insert(focus.app.pid) }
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
        if input.isPixel {
            try await checkPlacement(.point, focus)
        } else if !input.reachesHiddenApp {
            try await checkPlacement(.keyboard, focus)
        }
        try await checkTarget(focus)
        if !yielded { try await clearToAct(focus, &run, for: nil) }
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
        if run.windowsBefore[pid] == nil {
            run.windowsBefore[pid] = try await AppFinder(engine: engine, mac: mac).windowNumbers(
                of: pid, deadline: engineDeadline)
        }
        run.trace.add("windows-before", since: started, now: clock.now())
        started = clock.now()
        let settle = try await mac.watchSettle(focus.pid)
        run.trace.add("settle-watch", since: started, now: clock.now())
        var unverified = false
        let clipboard = clipboardBefore(input, focus, run)
        var clipboardChecked = false
        do {
            try await keepingKeyboard(focus, &run) { run in
                try await send(input, focus, &run, tag: tag, settable: settable, unverified: &unverified)
                clipboardChecked = await clipboardAfter(clipboard, focus, waiting: true, &run)
                let settling = clock.now()
                await settle.wait(deadline)
                run.trace.add("settle", since: settling, now: clock.now())
            }
        } catch {
            if !clipboardChecked { _ = await clipboardAfter(clipboard, focus, waiting: false, &run) }
            throw error
        }
        if !clipboardChecked { _ = await clipboardAfter(clipboard, focus, waiting: false, &run) }
        return unverified ? .unverified : .sent
    }

    /// How an input reached the app. Both mean it was delivered: `unverified` says the engine saw
    /// no sign of its effect (it may have none), which the call reports as a note.
    enum Delivery: Equatable {
        case sent
        case unverified
    }

    /// Sends the input and names what the engine refused in the agent's terms.
    private func send(
        _ input: EngineInput, _ focus: SessionState.Focus, _ run: inout Progress, tag: String,
        settable: ElementID?, unverified: inout Bool
    ) async throws {
        do {
            let sending = clock.now()
            defer { run.trace.add("input", since: sending, now: clock.now()) }
            try await send(input, focus, nameTag: tag, run)
        } catch EngineError.effectUnverified {
            unverified = true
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
    }

    /// The input in the background. Never in front: the person's front app, its windows and their
    /// keyboard stay theirs (D28), so an input only the front takes is refused before anything is
    /// sent, and the agent asks the person or finds another way.
    private func send(
        _ input: EngineInput, _ focus: SessionState.Focus, nameTag: String, _ run: Progress
    ) async throws {
        try await checkTarget(focus)
        guard await sessions.admits(session, agent: agent, at: clock.now()) else { throw SessionError.stopped }
        // Placement can change while waiting for the person or preparing the input.
        if input.isPixel {
            try await checkPlacement(.point, focus)
        } else if !input.reachesHiddenApp {
            try await checkPlacement(.keyboard, focus)
        }
        let keysTakeKeyboard = await keysNeedFront(input, focus, run)
        if input.needsFront || keysTakeKeyboard { throw EngineError.refused(.needsForeground) }
        guard deadline.remaining > .zero else { throw EngineError.appUnavailable }
        let macState = mac.macState()
        try macState.checkScreen()
        if input.writesTextOrKeys { try macState.checkTyping() }
        try await waitWhileModifiersHeld(focus)
        // `observing` cleared the person's activity before its reads; a pause since then still holds.
        if await sessions.isPaused(session, at: clock.now()) {
            throw SessionError.userActing(app: focus.app.name, typing: true)
        }
        try checkForNewUserInput(focus, run)
        do {
            try await engine.perform(input, to: focus.destination, nameTag: nameTag, deadline: engineDeadline)
        } catch .refused(.needsForeground) {
            try await checkPlacement(.keyboard, focus)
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
            try await deliver(.insert(text), focus, &run, yielded: true)
            return
        } catch EngineError.refused(.needsForeground) {
            // Nothing was inserted: the app takes no Accessibility insert there.
        }
        guard !text.unicodeScalars.contains(where: { "\n\r\t".unicodeScalars.contains($0) }) else {
            throw EngineError.refused(.needsForeground)
        }
        try await observing(focus, &run, effect: .text(text), step: "typing") { _ in .type(text) }
    }

    /// The name of the sheet a window shows, when it has one, for an `element_covered` detail. The
    /// revision may predate the sheet: then it is just "a sheet".
    private static func sheetName(in revision: Revision?) -> String? {
        guard let revision else { return nil }
        for line in revision.lines {
            guard let sheet = revision.element(line.id)?.element, sheet.role == "AXSheet" else { continue }
            return [sheet.title, sheet.description].compactMap { $0 }.first { !$0.isEmpty }
        }
        return nil
    }

    /// The element an input aimed at, for an `element_gone` detail.
    static func elementID(of input: EngineInput, in state: SessionState, window: Window) -> ElementID? {
        let locator: ElementLocator? =
            switch input {
            case .press(let locator, _), .clickElement(let locator, _), .setValue(let locator, _),
                .typeAt(let locator, _), .keyAt(let locator, _),
                .select(let locator, _, _), .scroll(.element(let locator), _, _):
                locator
            default: nil
            }
        guard let locator, let revision = state.revisions[window] else { return nil }
        return revision.lines.first { revision.element($0.id)?.element.locator == locator }?.id
    }
}
