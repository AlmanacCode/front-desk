// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Testing
import Wire

@testable import Core

struct SheetsMenuTests {
    private let chrome = App(pid: 8, name: "Chrome", bundleID: "com.google.Chrome")

    private func revision(_ roots: [Element], number: Int = 70) -> Revision {
        let window = Window(pid: 8, number: number, title: "Sheet")
        let read = WindowRead(window: window, appName: "Chrome", roots: roots, lineage: "one")
        var ids = ElementIDs()
        return Revision(read, previous: nil, ids: &ids)
    }

    @Test func menuShortcutsApplyOnlyToAnEnabledItemInTheOnlyTopLevelPage() {
        func menu(_ enabled: Bool) -> Element {
            Element(
                role: "AXWebArea",
                children: [
                    Element(
                        role: "AXMenuBar",
                        children: [
                            Element(role: "AXMenuItem", title: "File", enabled: enabled)
                        ])
                ])
        }
        func key(_ roots: [Element], _ page: Int = 0, app: App? = nil, click: Click = Click()) -> KeyChord? {
            let state = revision(roots)
            return SheetsMenu.route(
                for: state.element(ElementID(page + 2))?.element, page: ElementID(page), inPopup: false, in: state,
                app: app ?? chrome, click: click)?.chord
        }
        #expect(key([menu(true)]) == KeyChord(modifiers: [.control, .option], key: .character("f")))
        #expect(key([menu(false)]) == nil)
        #expect(key([menu(true)], app: App(pid: 8, name: "Chrome", bundleID: "example.app")) == nil)
        #expect(key([menu(true)], click: Click(button: .right)) == nil)
        #expect(key([menu(true)], click: Click(count: 2)) == nil)
        #expect(key([menu(true)], click: Click(modifiers: [.shift])) == nil)
        #expect(key([menu(true), menu(true)]) == nil)
        #expect(key([Element(role: "AXWebArea", children: [menu(true)])], 1) == nil)
    }

    @Test func openingAMenuRequiresANewPopupChoiceOnTheOriginalPage() {
        func page(_ title: String?, nested: Bool = false, number: Int = 70) -> Revision {
            let choices =
                title.map { [Element(role: "AXMenu", children: [Element(role: "AXMenuItem", title: $0)])] } ?? []
            let contents = nested ? [Element(role: "AXWebArea", children: choices)] : choices
            return revision([Element(role: "AXWebArea", children: contents)], number: number)
        }
        let route = SheetsMenu.open("f", page: ElementID(0))
        let previous = page("Undo")
        #expect(route.showsResult(page("Import i"), since: previous) == true)
        #expect(route.showsResult(page(nil), since: previous) == false)
        #expect(route.showsResult(previous, since: previous) == false)
        #expect(route.showsResult(nil, since: previous) == false)
        #expect(route.showsResult(page("Import i", number: 71), since: previous) == false)
        #expect(route.showsResult(page("Import i", nested: true), since: previous) == false)
    }

    @Test func importNeedsANewDialogAndDownloadNeedsAFormatChoice() {
        let original = revision([Element(role: "AXMenuItem", title: "Import i")])
        let closed = revision([])
        let unrelated = revision([Element(role: "AXDialog", title: "Print")])
        let picker = revision([Element(role: "AXWindow", subrole: "AXDialog", title: "Import file")])
        let entry = Element(role: "AXMenuItem", title: "Microsoft Excel (.xlsx) x")
        let format = revision([Element(role: "AXWebArea", children: [Element(role: "AXMenu", children: [entry])])])
        let page = revision([Element(role: "AXWebArea")])
        let download = SheetsMenu.fileDownload(page: ElementID(0))
        #expect(download.showsResult(revision([Element(role: "AXWebArea", children: [entry])]), since: page) == false)
        let important = revision([Element(role: "AXDialog", title: "Important changes")])
        #expect(SheetsMenu.fileImport.showsResult(important, since: original) == false)
        #expect(SheetsMenu.fileImport.showsResult(closed, since: original) == false)
        #expect(SheetsMenu.fileImport.showsResult(unrelated, since: original) == false)
        #expect(SheetsMenu.fileImport.showsResult(picker, since: original) == true)
        #expect(SheetsMenu.fileImport.showsResult(picker, since: picker) == false)
        #expect(download.showsResult(closed, since: original) == false)
        #expect(download.showsResult(format, since: page) == true)
        #expect(download.showsResult(format, since: format) == false)
    }
}
