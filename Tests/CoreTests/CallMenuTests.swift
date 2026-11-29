// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Core

extension CallTests {
    /// Native and web menus keep each choice within the call that opened the menu.
    @Test(arguments: [false, true]) func aMenuAnElementOpensIsChosenFromInTheSameCall(web: Bool) async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let popup = Element(
            role: web ? "AXMenuButton" : "AXPopUpButton", identity: ElementIdentity("category"),
            locator: ElementLocator("category"),
            title: "Category")
        func item(_ title: String, enabled: Bool? = nil) -> Element {
            Element(
                role: "AXMenuItem", identity: ElementIdentity(title), locator: ElementLocator(title), title: title,
                enabled: enabled, actions: ["AXPick"])
        }
        let menu = Element(
            role: "AXMenu", identity: ElementIdentity("menu"),
            children: [item("Travel"), item("Office supplies…"), item("Import", enabled: false)])
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        await engine.showingSheet(
            onInput: 0,
            Element(
                role: web ? "AXWebArea" : "AXGroup", identity: ElementIdentity("page"), title: "Controls",
                children: [popup]))
        _ = await call([line("set 1 Milk", .set(id: ElementID(1), text: "Milk"))], engine: engine, sessions: sessions)
            .run()
        await engine.showingSheet(
            onInput: 1,
            Element(
                role: web ? "AXWebArea" : "AXGroup", identity: ElementIdentity("page"), title: "Controls",
                children: [popup, menu]))

        let choose = line("menu 5 > office supplies", .menu(path: ["5", "office supplies"]))
        let reply = await call([choose], engine: engine, sessions: sessions).run()
        #expect(reply.problem == nil)
        #expect(reply.ran == [choose.text])
        let inputs = await engine.inputs
        #expect(inputs.count == 3)
        // The opener is clicked; the item is picked from the read that showed it.
        #expect(inputs.dropFirst().first == .clickElement(ElementLocator("category"), Click()))
        #expect(inputs.last == .press(ElementLocator("Office supplies…"), action: "AXPick"))

        let disabled = await call(
            [line("menu 5 > Import", .menu(path: ["5", "Import"]))], engine: engine, sessions: sessions
        ).run()
        #expect(disabled.problem?.type == .menuNotFound)
        #expect(disabled.problem?.detail.contains("disabled") == true)
        #expect(
            await Array(engine.inputs.dropFirst(inputs.count)) == [.clickElement(ElementLocator("category"), Click())])

        let missing = await call(
            [line("menu 5 > Food", .menu(path: ["5", "Food"]))], engine: engine, sessions: sessions
        ).run()
        #expect(missing.problem?.type == .menuNotFound)
        #expect(missing.problem?.detail.contains("“Travel”, “Office supplies…”") == true)
        #expect(missing.problem?.detail.contains("computer menu 5 > <item>") == true)

        let closing = await engine.inputs.count
        await engine.failing(at: closing + 1, with: .refused(.elementGone))
        let closed = await call([choose], engine: engine, sessions: sessions).run()
        #expect(closed.problem?.type == .menuNotFound)
        #expect(closed.problem?.context["ask"] == nil)
        #expect(await engine.inputs.count == closing + 2)

        let next = await engine.inputs.count
        await engine.showingSheet(
            onInput: next + 1,
            Element(role: "AXStaticText", identity: ElementIdentity("result"), title: "Selection applied"))
        let selected = await call([choose], engine: engine, sessions: sessions).run()
        #expect(selected.problem == nil)
        #expect(selected.output.contains("Selection applied"))
    }

    /// A browser that refuses the closed value write needs the person's help.
    @Test(arguments: [false, true])
    func aWebDropdownNeverOpensItsMenuOrSendsKeys(writeMayHaveRun: Bool) async throws {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let popup = Element(
            role: "AXPopUpButton", identity: ElementIdentity("category"), locator: ElementLocator("category"),
            title: "Category")
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        await engine.showingSheet(
            onInput: 0, Element(role: "AXWebArea", identity: ElementIdentity("page"), children: [popup]))
        _ = await call([line("set 1 Milk", .set(id: ElementID(1), text: "Milk"))], engine: engine, sessions: sessions)
            .run()
        await engine.failing(at: 1, with: writeMayHaveRun ? .deliveryUnconfirmed : .refused(.needsForeground))
        let reply = await call(
            [line("menu 5 > Travel", .menu(path: ["5", "Travel"]))], engine: engine, sessions: sessions
        )
        .run()
        if writeMayHaveRun {
            #expect(reply.problem?.type == .outcomeUnknown)
            #expect(reply.problem?.context["ask"] == nil)
        } else {
            #expect(reply.problem?.type == .waitingForPerson)
            let id = try #require(
                reply.problem?.context["ask"].flatMap { if case .string(let id) = $0 { id } else { nil } })
            #expect(await sessions.ask(id)?.step == "choose “Travel” in “Category”")
        }
        #expect(await Array(engine.inputs.dropFirst()) == [.setValue(ElementLocator("category"), "Travel")])
    }

    @Test func aPageMenuClickShowsItsOwnChoicesAndAViewerCannotPressDisabledImport() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let file = Element(
            role: "AXMenuItem", identity: ElementIdentity("file"), locator: ElementLocator("file"), title: "File")
        let bar = Element(role: "AXMenuBar", identity: ElementIdentity("bar"), children: [file])
        var page = Element(role: "AXWebArea", identity: ElementIdentity("page"), children: [bar])
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        await engine.showingSheet(onInput: 0, page)
        _ = await call([line("set 1 Milk", .set(id: ElementID(1), text: "Milk"))], engine: engine, sessions: sessions)
            .run()
        let unavailable = Element(
            role: "AXMenuItem", identity: ElementIdentity("import"), locator: ElementLocator("import"),
            title: "Import i", enabled: false)
        page.children.append(Element(role: "AXMenu", identity: ElementIdentity("menu"), children: [unavailable]))
        await engine.showingSheet(onInput: 1, page)
        let other = Window(pid: 7, number: 72, title: "Other sheet", frame: engine.window.frame)
        await engine.opening(WindowListing(window: other, zIndex: 3, onScreen: true))
        let opened = await call(
            [line("click 6", .click(target: .element(id: ElementID(6)), options: Click()))], engine: engine,
            sessions: sessions
        ).run()
        #expect(opened.output.contains("Import i") && !opened.output.contains("Other sheet"))
        let disabled = await call(
            [line("click 8", .click(target: .element(id: ElementID(8)), options: Click()))], engine: engine,
            sessions: sessions
        ).run()
        #expect(disabled.problem?.type == .menuNotFound && disabled.problem?.effect == Problem.Effect.none)
        #expect(await engine.inputs.count == 2)
    }

    enum SubmenuLayout: CaseIterable { case nested, separate, closed }

    @Test(arguments: SubmenuLayout.allCases)
    func aSubmenuChoosesItsOwnNewItemWhenTheParentOffersTheSameTitle(layout: SubmenuLayout) async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let opener = Element(
            role: "AXMenuButton", identity: ElementIdentity("file"), locator: ElementLocator("file"), title: "File")
        func item(_ token: String, _ title: String, children: [Element] = []) -> Element {
            Element(
                role: "AXMenuItem", identity: ElementIdentity(token), locator: ElementLocator(token), title: title,
                actions: ["AXPick"], children: children)
        }
        func page(_ choices: [Element]) -> Element {
            let menu = Element(role: "AXMenu", identity: ElementIdentity("root-menu"), children: choices)
            return Element(
                role: "AXWebArea", identity: ElementIdentity("page"),
                children: choices.isEmpty ? [opener] : [opener, menu])
        }
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        await engine.showingSheet(onInput: 0, page([]))
        _ = await call([line("set 1 Milk", .set(id: ElementID(1), text: "Milk"))], engine: engine, sessions: sessions)
            .run()
        let sibling = item("root-format", "Format")
        await engine.showingSheet(onInput: 1, page([sibling, item("download", "Download")]))
        let formats = Element(
            role: "AXMenu", identity: ElementIdentity("formats"), children: [item("nested-format", "Format")])
        switch layout {
        case .nested:
            await engine.showingSheet(onInput: 2, page([sibling, item("download", "Download", children: [formats])]))
        case .separate:
            var next = page([sibling, item("download", "Download")])
            next.children.append(formats)
            await engine.showingSheet(onInput: 2, next)
        case .closed:
            break
        }
        // A new sibling can appear while File is opening. Its controls belong to another page.
        let siblingWindow = Window(pid: 7, number: 72, title: "Another document", frame: engine.window.frame)
        await engine.opening(WindowListing(window: siblingWindow, zIndex: 3, onScreen: true))
        let choose = line("menu 5 > Download > Format", .menu(path: ["5", "Download", "Format"]))
        let result = await call([choose], engine: engine, sessions: sessions).run()
        if layout == .closed {
            #expect(result.problem?.type == .menuNotFound)
            #expect(result.problem?.context["ask"] == nil)
            #expect(await engine.inputs.count == 3)
            return
        }
        #expect(result.problem == nil)
        #expect(!result.output.contains("Another document"))
        #expect(await engine.destinations.allSatisfy { $0 == .window(engine.window) })
        #expect(
            await Array(engine.inputs.dropFirst()) == [
                .clickElement(ElementLocator("file"), Click()), .press(ElementLocator("download"), action: "AXPick"),
                .press(ElementLocator("nested-format"), action: "AXPick"),
            ])
    }
}
