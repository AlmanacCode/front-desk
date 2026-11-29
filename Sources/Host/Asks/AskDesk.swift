// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import Wire

/// The person's side of the ask loop. Shows each open ask on its agent's tile and in the menu,
/// escalates one left unanswered to a notification when the person allowed that, and carries out
/// their answer: their click brings the exact window in front (the one time Front Desk changes
/// the front app, and only because they asked), Not now declines, Done finishes. Once a step in
/// their hands is done, it hands them back to the app they were in, unless they choose Stay.
@MainActor
final class AskDesk {
    private let sessions: Sessions
    private let liveView: LiveView
    private let notices: AskNotices
    /// Told before this brings a window forward for the person, so it is not taken for an app's own.
    private let front: FrontKeeper
    /// Every ask as last heard, by id.
    private var known: [String: Ask] = [:]
    /// The app each ask's person was in when they answered it: where they go back to.
    private var returnTo: [String: pid_t] = [:]
    /// Asks done and being handed back: the face says so for a moment.
    private var handingBack: [String: String] = [:]
    private var stayed: Set<String> = []
    /// The person's own front app, kept up to date, so a notification click (which brings Front
    /// Desk forward) still knows where they came from.
    private var personsFront: pid_t?
    private var observer: (any NSObjectProtocol)?
    private var timer: Timer?

    init(sessions: Sessions, liveView: LiveView, notices: AskNotices, front: FrontKeeper) {
        self.front = front
        self.sessions = sessions
        self.liveView = liveView
        self.notices = notices
        personsFront = NSWorkspace.shared.frontmostApplication?.processIdentifier
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let pid = app?.processIdentifier
            MainActor.assumeIsolated {
                guard let self, let pid, pid != getpid() else { return }
                self.personsFront = pid
            }
        }
        liveView.askActions = AskFace.Actions(
            primary: { [weak self] id in self?.answer(id, yes: true) },
            notNow: { [weak self] id in self?.answer(id, yes: false) },
            done: { [weak self] id in self?.done(id) },
            stay: { [weak self] id in self?.stay(id) })
        notices.answer = { [weak self] id, yes in self?.answer(id, yes: yes) }
    }

    /// Every ask, after any change, from the sessions.
    func apply(_ all: [Ask]) {
        for ask in all {
            let before = known[ask.id]
            if case .done(let how, _) = ask.phase, before?.isPersonsTurn == true { handBack(ask, how) }
            if !ask.isOpen { notices.withdraw(ask.id) }
        }
        known = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        returnTo = returnTo.filter { known[$0.key] != nil }
        showFaces()
        watch()
    }

    /// The primary button (Sign in, Show me) or Not now, from the tile, the menu or a notification.
    func answer(_ id: String, yes: Bool) {
        guard let ask = known[id], ask.phase == .waiting else { return }
        notices.withdraw(id)
        guard yes else {
            // Not now; in the person's own window, Keep it, which also ends the agent's hold of it.
            let keeps = ask.reason == .yourWindow
            Task { [sessions] in
                if keeps { await sessions.keep(id, at: .now) } else { await sessions.decline(id, at: .now) }
            }
            return
        }
        guard ask.raisesWindow else {
            // Carry on: the person is already in the window; nothing comes forward.
            Task { [sessions] in await sessions.carryOn(id, at: .now) }
            return
        }
        if let front = personsFront, front != ask.app.pid, front != ask.window?.pid { returnTo[id] = front }
        front.expect(ask.window?.pid ?? ask.app.pid)
        Task { [sessions] in
            // The turn starts before the window comes forward: nobody reads it from then on.
            await sessions.personsTurn(id, at: .now)
            if ask.reason == .firstOpen {
                await openForPerson(ask.app)
            } else if let window = ask.window {
                let found = await WindowRaise.raise(pid: window.pid, number: window.number)
                if !found { Log.ui.notice("Ask: the window to bring forward was not found") }
            } else {
                _ = NSRunningApplication(processIdentifier: ask.app.pid)?.activate(options: [])
            }
        }
    }

    /// The person explicitly chose Open app. If macOS asks for approval, they answer it.
    private func openForPerson(_ app: App) async {
        let url =
            app.path.map { URL(filePath: $0) }
            ?? app.bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        guard let url else { return }
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        } catch {
            Log.ui.notice("Ask: could not open the app: \(error, privacy: .private)")
        }
    }

    func done(_ id: String) {
        Task { [sessions] in await sessions.finish(id, .personSaidDone, at: .now) }
    }

    func stay(_ id: String) {
        stayed.insert(id)
        handingBack[id] = nil
        showFaces()
    }

    /// The person is back where they were, if they are still in the agent's window: the face says
    /// so for a moment (with Stay), then their app comes back. If they already moved on, nothing
    /// moves.
    private func handBack(_ ask: Ask, _ how: Ask.Done) {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard how != .personLeft, let previous = returnTo[ask.id], front == ask.app.pid || front == ask.window?.pid,
            let app = NSRunningApplication(processIdentifier: previous), !app.isTerminated
        else { return }
        handingBack[ask.id] = app.localizedName ?? "your app"
        Timer.scheduledTimer(withTimeInterval: Timing.askHandBack.timeInterval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let stayed = self.stayed.remove(ask.id) != nil
                self.handingBack[ask.id] = nil
                self.showFaces()
                let stillThere = NSWorkspace.shared.frontmostApplication?.processIdentifier
                guard !stayed, stillThere == ask.app.pid || stillThere == ask.window?.pid else { return }
                Log.ui.info("Ask: handed the person back to their app")
                self.front.expect(app.processIdentifier)
                _ = app.activate(options: [])
            }
        }
    }

    private func showFaces() {
        var faces: [(face: AskFace, working: WorkingWindow)] = []
        for ask in known.values.sorted(by: { $0.openedAt < $1.openedAt }) {
            guard let window = ask.window else { continue }
            let look: AskFace.Look
            if let app = handingBack[ask.id] {
                look = .handingBack(app: app)
            } else if ask.isPersonsTurn {
                look = .personsTurn(veiled: ask.reason.isPrivate)
            } else if ask.phase == .waiting {
                look = .asking
            } else {
                continue
            }
            let working = WorkingWindow(
                session: ask.session, agent: ask.agent, nameTag: ask.nameTag, app: ask.app, window: window)
            faces.append((AskFace(ask, look: look), working))
        }
        liveView.show(asks: faces)
    }

    /// While an ask waits, look once a second whether it has gone unanswered long enough for a
    /// notification.
    private func watch() {
        let waiting = known.values.filter { $0.phase == .waiting }
        guard !waiting.isEmpty else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Timing.askNoticeLook.timeInterval, repeats: true) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.escalate() }
        }
    }

    private func escalate() {
        let now = ContinuousClock.now
        for ask in known.values where ask.phase == .waiting && now - ask.openedAt >= Timing.askUnseen {
            notices.post(ask)
        }
    }
}
