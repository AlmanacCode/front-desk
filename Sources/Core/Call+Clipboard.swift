// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Wire

/// "Your clipboard stays yours". Front Desk never writes the clipboard for an agent, but an app
/// does when the agent asks it to copy or cut (⌘C, ⌘X, Edit > Copy, a menu's Copy item): the copy
/// would replace what the person copied, and their next paste would put in the agent's text. So
/// around such an input the person's clipboard is kept, and put back as soon as the app has
/// written it. What the app copied is kept for the agent instead: its paste (⌘V, Edit > Paste)
/// puts that text in by Accessibility, exactly, without the clipboard. Any other input that
/// changes the clipboard (a web page's copy button) is told to the agent and the person: there was
/// nothing kept to put back.
extension Call {
    /// What the clipboard held just before one input.
    struct ClipboardBefore {
        let copies: Bool
        /// The person's clipboard, when the input copies and it could be kept.
        let kept: ClipboardContents?
        let count: Int
        let at: ContinuousClock.Instant
    }

    func clipboardBefore(_ input: EngineInput, _ focus: SessionState.Focus, _ run: Progress) -> ClipboardBefore {
        let copies = Self.copies(input, in: run.state, window: focus.window)
        return ClipboardBefore(
            copies: copies, kept: copies ? mac.clipboard.keep() : nil, count: mac.clipboard.count(), at: clock.now())
    }

    /// Puts the person's clipboard back if the input wrote it. With `waiting`, an input that copies
    /// is given `Timing.copyLands` for the app to write: the app copies when it handles the event,
    /// after the input was sent, and the sooner the person's clipboard is back the shorter the
    /// moment their own paste would get the agent's text. Returns whether the clipboard changed and
    /// was dealt with; false means look again later.
    func clipboardAfter(
        _ before: ClipboardBefore, _ focus: SessionState.Focus, waiting: Bool, _ run: inout Progress
    ) async -> Bool {
        var count = mac.clipboard.count()
        if waiting && before.copies {
            let until = clock.now() + Timing.copyLands
            while count == before.count, clock.now() < until {
                do { try await clock.sleep(Timing.copyPoll) } catch { break }
                count = mac.clipboard.count()
            }
            // The count moves when the app declares what it copies, and the data follows within the
            // same event; one more look lets it land before it is read.
            if count != before.count { try? await clock.sleep(Timing.copyPoll) }
        }
        guard count != before.count else { return false }
        // The person was at work meanwhile and may have copied something themselves: putting back
        // the older clipboard could lose that, so it stays as it is, and both are told.
        if let last = mac.lastUserInputAnywhere(), last.at >= before.at {
            run.notes.append(
                "The person was using the Mac while this ran, and the clipboard changed; \(Product.name) left it as it "
                    + "is. It may hold what the app copied.")
            await sessions.note(.clipboardChanged, app: focus.app.name, session: session)
            return true
        }
        if before.copies, let kept = before.kept {
            // A file or a picture can only be pasted from the clipboard itself, so a copy of one stays
            // there for the agent's paste, and the person is told.
            guard let copied = mac.clipboard.text() else {
                run.state.copied = nil
                run.notes.append(
                    "The app copied something that is not text (a file or a picture), which replaced the "
                        + "person's clipboard. Paste it where it goes, then tell the person their clipboard changed.")
                await sessions.note(.clipboardChanged, app: focus.app.name, session: session)
                return true
            }
            if mac.clipboard.restore(kept) {
                run.state.copied = AgentCopy(text: copied, personsClipboard: kept.digest)
                run.notes.append(Self.copiedNote(copied))
                Log.sessions.info(
                    "Put the user's clipboard back after \(focus.app.name, privacy: .public) copied for an agent")
                return true
            }
        }
        Log.sessions.error(
            "An input to \(focus.app.name, privacy: .public) changed the user's clipboard and it could not be put back")
        run.notes.append("This also changed the person's clipboard; \(Product.name) could not put theirs back.")
        await sessions.note(.clipboardChanged, app: focus.app.name, session: session)
        return true
    }

    /// The agent's paste after the agent copied: the copied text, put in exactly, never the
    /// person's clipboard (which holds the person's own copy again). Nil when the agent has no copy,
    /// or the clipboard changed since: the person copied something new, and the paste is theirs.
    func pastesCopy(_ chord: KeyChord, _ run: Progress) -> String? {
        guard chord.modifiers == [.command], chord.key == .character("v") else { return nil }
        return agentCopy(run)
    }

    func pastesCopy(menu path: [String], _ run: Progress) -> String? {
        guard Self.menuTitle(path.last) == "paste" else { return nil }
        return agentCopy(run)
    }

    private func agentCopy(_ run: Progress) -> String? {
        guard let copied = run.state.copied, mac.clipboard.keep()?.digest == copied.personsClipboard else {
            return nil
        }
        return copied.text
    }

    static func copiedNote(_ copied: String) -> String {
        "The app copied \(copied.count) characters. \(Product.name) put the person's clipboard back and keeps the copy "
            + "for you: key cmd+v or menu Edit > Paste puts it in."
    }

    /// Whether the input asks the app to copy or cut: ⌘C or ⌘X, a menu path ending in Copy or Cut,
    /// or a menu item titled Copy or Cut clicked or pressed by its ID.
    static func copies(_ input: EngineInput, in state: SessionState, window: Window?) -> Bool {
        switch input {
        case .key(let chord), .keyAt(_, let chord):
            return chord.modifiers == [.command] && [.character("c"), .character("x")].contains(chord.key)
        case .menu(let path):
            return ["copy", "cut"].contains(menuTitle(path.last))
        case .press, .clickElement:
            guard let window, let id = elementID(of: input, in: state, window: window),
                let element = state.element(id)?.element.element, element.role == "AXMenuItem"
            else { return false }
            return ["copy", "cut"].contains(menuTitle(element.title))
        default:
            return false
        }
    }

    private static func menuTitle(_ title: String?) -> String? {
        title?.trimmingCharacters(in: .whitespaces).lowercased()
    }
}
