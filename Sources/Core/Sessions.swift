// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
public import Wire

/// Every agent's use of the Mac: one record per session, the apps each holds, and the gate every
/// call passes first. The one authority for who is working on what, and for which apps agents are
/// kept out of; the menu only hears its events.
///
/// Times are passed in, never read from a clock here, so the rules are tested with chosen instants.
public actor Sessions {
    /// Changes for the menu, in order. One consumer: the host's model.
    public nonisolated let events: AsyncStream<SessionEvent>
    private let continuation: AsyncStream<SessionEvent>.Continuation
    private let stops: StopSwitch
    private var protection: ProtectedApps
    private var savedIDs: SavedElementIDs
    private var records: [SessionKey: Record] = [:]
    /// A name can still be visible in Recently after its session state is discarded.
    private var recentNames: [SessionKey: (tag: String, expires: ContinuousClock.Instant)] = [:]
    /// Whether an agent process still runs. An exited agent's turn is certainly over.
    private let alive: @Sendable (ProcessIdentity) -> Bool
    /// Whether an app's process still runs. A session cannot be working in an app that quit, and
    /// the same app opened again is a new process the session takes anew.
    private let running: @Sendable (Int32) -> Bool
    /// A nil window reserves the app and its menu when no document is open.
    private struct Hold: Hashable {
        let app: Int32
        let window: Window?
        let observation: Bool

        init(app: Int32, window: Window?, observation: Bool = false) {
            self.app = app
            self.window = window
            self.observation = observation
        }

        func overlaps(_ other: Hold) -> Bool {
            if observation || other.observation { return false }
            if let window, let target = other.window { return window == target }
            return app == other.app
        }
    }

    /// Keyboard and menu commands take turns in the app. Other input takes a turn in its window.
    private struct InputTurn {
        var owner: SessionKey
        var active: Hold?
        var waiting: [CheckedContinuation<Void, Never>] = []
    }
    private var inputTurns: [Destination: InputTurn] = [:]
    /// The latest input completion in a window, or in the app as a whole for menu commands.
    /// A read-only observer needs a fresh tree before it acts on a window a peer changed.
    private struct InputStamp {
        let owner: SessionKey
        let at: ContinuousClock.Instant
    }
    private var lastInputs: [Hold: InputStamp] = [:]
    /// Windows the person gave back with Carry on, and when.
    private var handedBack: [Window: ContinuousClock.Instant] = [:]
    /// The moments agents need the person (`Sessions+Asks.swift`).
    var asks: Asks

    /// One session can have several calling processes: subagents of one conversation share its key.
    /// IDs and windows stay session-wide; each process has its own current app, and lets go only of
    /// the apps no other process of the session is using.
    private struct Record {
        var agent: Agent
        var apps: [App] = []
        /// The calling processes that use each held destination.
        var users: [Hold: Set<ProcessIdentity>] = [:]
        /// Windows the person kept for themselves (Keep it): the session may not take them again.
        var kept: Set<Window> = []
        /// Each calling process's current app and window, so one caller's `app` never redirects
        /// another's `type`.
        var focus: [ProcessIdentity: SessionState.Focus] = [:]
        /// The process whose current app `state.current` is.
        var focusOwner: ProcessIdentity?
        var lastCall: ContinuousClock.Instant
        var state = SessionState()
        /// Replaced the moment it is released: a running call keeps the one it began with, which
        /// the engine then refuses, and the next call takes this one.
        var engineSession: EngineSession
        var nameTag: String { engineSession.nameTag }
        /// A call of this session is running; the next one waits for it.
        var busy = false
        var waiting: [CheckedContinuation<Void, Never>] = []
        /// Apps released since the session's last call began, handed to its next call.
        var released: Set<Int32> = []
        /// The app whose user the session is waiting for.
        var waitingIn: String?
        /// Until when its inputs wait: the person was typing while their keyboard was being given
        /// back from one of its apps.
        var pausedUntil: ContinuousClock.Instant?
    }

    /// `askStart` seeds ask ids: the host picks it at random, so an id from before a restart names
    /// no ask now.
    public init(
        stops: StopSwitch, protection: ProtectedApps, savedIDs: SavedElementIDs = SavedElementIDs(file: nil),
        askStart: Int = 0xA7F2, alive: @escaping @Sendable (ProcessIdentity) -> Bool = { _ in true },
        running: @escaping @Sendable (Int32) -> Bool = { _ in true }
    ) {
        self.stops = stops
        self.protection = protection
        self.savedIDs = savedIDs
        self.alive = alive
        self.running = running
        asks = Asks(start: askStart)
        (events, continuation) = AsyncStream.makeStream(of: SessionEvent.self)
    }

    /// Holds a window, or the app menu when there is no window. Selecting a default window
    /// may show it read-only when a different session already holds it.
    public func acquire(
        _ app: App, window: Window? = nil, observing: Bool = false,
        for session: SessionKey, agent: Agent, at now: ContinuousClock.Instant
    ) throws(SessionError) {
        try begin(session, agent: agent, at: now)
        try check(app, for: session)
        // A command can still name an app that quit; it hears `app_quit`, and nothing is held.
        guard running(app.pid) else { return }
        let hold = Hold(app: app.pid, window: observing ? nil : window, observation: observing)
        if !observing, let window, records[session]?.kept.contains(window) == true {
            throw .windowInUse(app: app.name, holder: "The person", window: window.title)
        }
        if !observing, let error = conflict(hold, app: app, session: session) { throw error }
        records[session]?.users[hold, default: []].insert(agent.process)
        if window != nil, !observing {
            let menu = Hold(app: app.pid, window: nil)
            records[session]?.users[menu]?.remove(agent.process)
            if records[session]?.users[menu]?.isEmpty == true { records[session]?.users[menu] = nil }
        }
        guard records[session]?.apps.contains(where: { $0.pid == app.pid }) == false else { return }
        records[session]?.apps.append(app)
        publishWorking()
    }

    func sharesApp(_ app: App, for session: SessionKey) -> Bool {
        records.contains { key, record in
            key != session && record.users.keys.contains { $0.app == app.pid && !$0.observation }
        }
    }

    private func conflict(_ hold: Hold, app: App, session: SessionKey) -> SessionError? {
        let exclusive = inputTurns.values.compactMap { turn in
            turn.owner != session && turn.active?.overlaps(hold) == true ? turn.owner : nil
        }.min { $0.rawValue < $1.rawValue }
        let holder = exclusive ?? conflictingSession(hold, excluding: session)
        guard let holder, let record = records[holder] else { return nil }
        return .windowInUse(
            app: app.name, holder: record.nameTag, window: hold.window?.title)
    }

    /// A short-lived MCP client can exit between two inputs, before the next sweep.
    /// Check only actual conflicts. Never evict an in-flight call, even if its caller died.
    private func conflictingSession(_ hold: Hold, excluding session: SessionKey) -> SessionKey? {
        let conflicts = records.keys.filter { key in
            key != session && records[key]?.users.keys.contains(where: { $0.overlaps(hold) }) == true
        }
        for key in conflicts.sorted(by: { $0.rawValue < $1.rawValue }) {
            guard let record = records[key] else { continue }
            if record.busy { return key }
            let callers = record.users.filter { $0.key.overlaps(hold) }.values
            releaseExited(key, users: Set(callers.joined()))
            if records[key]?.users.keys.contains(where: { $0.overlaps(hold) }) == true { return key }
        }
        return nil
    }

    private func releaseExited(_ key: SessionKey, users: Set<ProcessIdentity>) {
        let exited = users.filter { !alive($0) }
        if !exited.isEmpty { release(key, leaving: exited) }
    }

    /// Takes a turn per app before preparing or sending any input. Ownership is checked after
    /// waiting, since Stop or end may have released the window during the wait.
    func beginInput(
        _ focus: SessionState.Focus, input: EngineInput, session: SessionKey, agent: Agent,
        deadline: Deadline, clock: CallClock, lastWindowOutput: ContinuousClock.Instant? = nil
    ) async throws -> Bool {
        let pid = focus.app.pid
        let lane = Self.inputLane(focus, input)
        let waited = inputTurns[lane] != nil
        if waited {
            await withCheckedContinuation { inputTurns[lane]?.waiting.append($0) }
            inputTurns[lane]?.owner = session
        } else {
            inputTurns[lane] = InputTurn(owner: session)
        }
        do {
            guard admits(session, agent: agent, at: clock.now()) else { throw SessionError.stopped }
            guard deadline.remaining > .zero else { throw EngineError.appUnavailable }
            let hold = Hold(app: pid, window: focus.window)
            guard records[session]?.users[hold]?.contains(agent.process) == true else {
                throw SessionError.appChanged(app: focus.app.name, why: .unseen)
            }
            let active = input.requiresWholeApp ? Hold(app: pid, window: nil) : hold
            if let error = conflict(active, app: focus.app, session: session) { throw error }
            if let lastWindowOutput, peerChanged(hold, after: lastWindowOutput, session: session) {
                throw SessionError.appChanged(app: focus.app.name, why: .unseen)
            }
            inputTurns[lane]?.active = active
            return waited
        } catch {
            endInput(lane)
            throw error
        }
    }

    private func peerChanged(_ hold: Hold, after seen: ContinuousClock.Instant, session: SessionKey) -> Bool {
        let stamps = [lastInputs[hold], lastInputs[Hold(app: hold.app, window: nil)]]
        return stamps.compactMap { $0 }.contains { $0.owner != session && seen <= $0.at }
    }

    private static func inputLane(_ focus: SessionState.Focus, _ input: EngineInput) -> Destination {
        if input.usesAppKeyboard || input.requiresWholeApp { return .app(focus.app.pid) }
        return focus.destination
    }

    func finishInput(
        _ focus: SessionState.Focus, input: EngineInput, session: SessionKey, changedAt: ContinuousClock.Instant?
    ) {
        let lane = Self.inputLane(focus, input)
        if let changedAt, let active = inputTurns[lane]?.active {
            lastInputs[active] = InputStamp(owner: session, at: changedAt)
        }
        endInput(lane)
    }

    private func endInput(_ lane: Destination) {
        inputTurns[lane]?.active = nil
        if let next = inputTurns[lane]?.waiting.first {
            inputTurns[lane]?.waiting.removeFirst()
            next.resume()
        } else {
            inputTurns[lane] = nil
        }
    }

    /// Refuses an app agents are kept out of, before anything opens or reads it. The refusal is
    /// listed in Recently, so the user sees which agent tried.
    public func check(_ app: App, for session: SessionKey) throws(SessionError) {
        do {
            try protection.check(app)
        } catch {
            if let record = records[session] { note(.keptOut, app: error.appName ?? app.name, record: record, session) }
            throw error
        }
    }

    /// Whether agents are kept out of the app, for `apps`.
    public func isProtected(_ app: App) -> Bool {
        protection.isProtected(app)
    }

    /// The user changed which apps agents are kept out of. Applies to the next check, including
    /// apps a session already holds.
    public func protect(_ protection: ProtectedApps) {
        self.protection = protection
    }

    /// Hands a call the session's state, after the Stop check, and waits while another call of the
    /// same session runs: two calls must not number elements or move baselines at once.
    public func checkOut(
        _ session: SessionKey, agent: Agent, at now: ContinuousClock.Instant
    ) async throws(SessionError) -> SessionState {
        try begin(session, agent: agent, at: now)
        while records[session]?.busy == true {
            await withCheckedContinuation { continuation in records[session]?.waiting.append(continuation) }
        }
        try begin(session, agent: agent, at: now)
        records[session]?.busy = true
        takeFocus(session, for: agent.process)
        if let released = records[session]?.released, !released.isEmpty {
            records[session]?.state.released.formUnion(released)
            records[session]?.released = []
        }
        if let current = records[session]?.engineSession, records[session]?.state.engineSession != current {
            records[session]?.state.engineSession = current
            records[session]?.state.cursorShown = false
        }
        return records[session]?.state ?? SessionState()
    }

    /// Takes back the state a call built up and lets the session's next call run.
    public func checkIn(_ session: SessionKey, state: SessionState, at now: ContinuousClock.Instant) {
        guard let record = records[session] else { return }
        records[session]?.state = state
        if let owner = record.focusOwner { records[session]?.focus[owner] = state.current }
        noteWindow(session, state, before: record)
        records[session]?.busy = false
        records[session]?.lastCall = now
        savedIDs.record(state.ids.nextValue, for: session)
        if let next = records[session]?.waiting.first {
            records[session]?.waiting.removeFirst()
            next.resume()
        }
    }

    /// Whether the session may go on: checked between the lines of a batch and while it waits for
    /// the user, so a Stop takes effect before the next action.
    public func admits(_ session: SessionKey, agent: Agent, at now: ContinuousClock.Instant) -> Bool {
        stops.admit(session, agent: agent, at: now)
    }

    /// Front Desk gave the person their keyboard back from these processes while they were using
    /// it. Every session holding one of them waits `Timing.keyboardPause` before its next input,
    /// and Recently says what happened.
    public func pause(holding pids: Set<Int32>, at now: ContinuousClock.Instant) {
        for (key, record) in records.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            guard let app = record.apps.first(where: { pids.contains($0.pid) }) else { continue }
            records[key]?.pausedUntil = now + Timing.keyboardPause
            note(.keyboardReturned, app: app.name, record: record, key)
        }
    }

    /// Whether the session's inputs wait now, after `pause`.
    public func isPaused(_ session: SessionKey, at now: ContinuousClock.Instant) -> Bool {
        records[session]?.pausedUntil.map { now < $0 } ?? false
    }

    /// The session started or stopped waiting for the user of `app`; the menu says so.
    public func waiting(_ session: SessionKey, in app: String?) {
        guard records[session] != nil, records[session]?.waitingIn != app else { return }
        records[session]?.waitingIn = app
        publishWorking()
    }

    /// One step for Recently.
    public func note(_ step: RecentStep, app: String?, session: SessionKey) {
        guard let record = records[session] else { return }
        note(step, app: app, record: record, session)
    }

    /// The session's last command ran without its answer reaching the agent (its shell gave up on
    /// it): the next output says so first. `command` is how that output names it.
    public func cutOff(_ session: SessionKey, command: String) {
        guard let record = records[session] else { return }
        let app = record.state.current?.app.name
        records[session]?.state.cutOff = app.map { "\(command) in \($0)" } ?? command
        // The call moved the baselines and marked its apps seen, but the agent read none of it: its
        // next output is the whole tree, and its next action on those apps looks first.
        records[session]?.state.baselines.removeAll()
        records[session]?.state.lastWindowOutput.removeAll()
        records[session]?.state.released.formUnion(record.state.lastOutput.keys)
        note(.cutOff, app: app, record: record, session)
    }

    /// The cursor and live tile share one numbered name for the lifetime of the session.
    private func nameTag(for agent: Agent) -> String {
        let name = agent.name == "Claude Code" ? "Claude" : agent.name
        var taken = Set(records.values.map(\.nameTag))
        taken.formUnion(recentNames.values.map(\.tag))
        var number = 1
        while taken.contains("\(name) \(number)") { number += 1 }
        return "\(name) \(number)"
    }

    /// `computer end`: releases the apps the calling process used, unless another process of the
    /// session still uses them. Returns the apps let go.
    public func end(_ session: SessionKey, agent: Agent, at now: ContinuousClock.Instant) throws(SessionError) -> [App]
    {
        try begin(session, agent: agent, at: now)
        return release(session, leaving: [agent.process])
    }

    /// The calling process's own current app becomes the session state's. A process new to the
    /// session takes over the current app of the one before it only when that one has exited (a
    /// restarted agent continuing its conversation); beside a live one it chooses its own.
    private func takeFocus(_ session: SessionKey, for process: ProcessIdentity) {
        guard let record = records[session], record.focusOwner != process else { return }
        if let previous = record.focusOwner {
            records[session]?.focus[previous] = record.state.current
        }
        records[session]?.focusOwner = process
        if let own = record.focus[process] {
            records[session]?.state.current = own
        } else if let previous = record.focusOwner, alive(previous) {
            records[session]?.state.current = nil
        }
    }

    /// What `end` prints: which apps were let go, in the order the session took them.
    public nonisolated static func releaseText(_ released: [String]) -> String {
        guard !released.isEmpty else { return "You were not using any app, so nothing changed." }
        return "Released \(released.spokenList). Their windows stay as they are."
    }

    /// The user pressed Stop: every session a mark names, by key or by agent process, lets go of
    /// its apps at once. The marks themselves already refuse its next call.
    public func stopped(_ marks: [StopSwitch.Mark], at now: ContinuousClock.Instant) {
        let named = records.filter { key, record in
            marks.contains { $0.session == key || $0.agent == record.agent.process }
        }
        if asks.stopped(Set(named.keys), at: now) { publishAsks() }
        for (key, record) in named.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let apps = release(key)
            // Recently lists the agents the user actually interrupted, not every session that
            // called in the last half hour and is long finished.
            guard !apps.isEmpty || now - record.lastCall < Timing.idleRelease else { continue }
            let names: [String?] = apps.isEmpty ? [nil] : apps.map(\.name)
            for app in names {
                note(.stoppedByUser, app: app, record: record, key)
            }
        }
    }

    /// Releases sessions idle for `Timing.idleRelease`, the apps whose every user process has
    /// exited, and the apps that quit; forgets sessions idle for `Timing.sessionRecord`, and lifts
    /// Stops whose agent went quiet. A session in the middle of a call is never released: a call
    /// may wait minutes for the user.
    public func sweep(at now: ContinuousClock.Instant) {
        stops.clearExpired(at: now)
        if asks.sweep(at: now) { publishAsks() }
        for (key, record) in records where !record.apps.isEmpty && !record.busy {
            if now - record.lastCall >= Timing.idleRelease {
                if Log.timingEnabled { Log.timing.info("Presence idle release") }
                release(key)
            } else {
                releaseExited(key, users: Set(record.users.values.joined()))
                let quit = Set(record.apps.map(\.pid).filter { !running($0) })
                if !quit.isEmpty { release(key, only: quit) }
            }
        }
        for (key, record) in records where now - record.lastCall >= Timing.sessionRecord && !record.busy {
            recentNames[key] = (record.nameTag, record.lastCall + Timing.recentlyKept)
            records[key] = nil
        }
        recentNames = recentNames.filter { $0.value.expires > now }
        let usedApps = Set(records.values.flatMap { $0.apps.map(\.pid) })
        lastInputs = lastInputs.filter { usedApps.contains($0.key.app) }
    }

    /// The sessions holding apps now.
    public var working: [WorkingSession] {
        records.filter { !$0.value.apps.isEmpty }
            .sorted { $0.key.rawValue < $1.key.rawValue }
            .map {
                WorkingSession(
                    session: $0.key, nameTag: $0.value.nameTag, apps: $0.value.apps.map(\.name),
                    waitingIn: $0.value.waitingIn)
            }
    }

    /// The gate every session-bound call passes first: a stopped agent goes no further, by its
    /// session or by its process. Records the call, which keeps the session's apps held.
    func begin(_ session: SessionKey, agent: Agent, at now: ContinuousClock.Instant) throws(SessionError) {
        guard stops.admit(session, agent: agent, at: now) else {
            Log.sessions.info("Refused a call from \(agent.name, privacy: .public): stopped by the user")
            throw .stopped
        }
        if records[session] == nil {
            let tag = recentNames.removeValue(forKey: session)?.tag ?? nameTag(for: agent)
            var record = Record(agent: agent, lastCall: now, engineSession: EngineSession(nameTag: tag))
            record.state.ids = ElementIDs(startingAt: savedIDs.next(for: session))
            records[session] = record
        }
        // The latest agent wins: under T3 Code a thread's key outlives the agent process behind it.
        records[session]?.agent = agent
        records[session]?.lastCall = now
    }

    /// Lets go of the session's apps: every one, or, `leaving` some processes, those no other
    /// process of the session still uses, or `only` the apps with these pids. The engine session ends
    /// with the last app.
    @discardableResult
    private func release(
        _ session: SessionKey, leaving processes: Set<ProcessIdentity>? = nil, only pids: Set<Int32>? = nil
    ) -> [App] {
        guard let record = records[session] else { return [] }
        var apps = record.apps
        if let pids { apps = apps.filter { pids.contains($0.pid) } }
        if let processes {
            for hold in record.users.keys {
                records[session]?.users[hold]?.subtract(processes)
                if records[session]?.users[hold]?.isEmpty == true { records[session]?.users[hold] = nil }
            }
            apps = record.apps.filter { app in
                records[session]?.users.keys.contains { $0.app == app.pid } != true
            }
        }
        let kept = record.apps.filter { app in !apps.contains(app) }
        guard !apps.isEmpty else { return [] }
        records[session]?.apps = kept
        if processes == nil {
            for hold in record.users.keys where pids?.contains(hold.app) ?? true {
                records[session]?.users[hold] = nil
            }
        }
        if kept.isEmpty { records[session]?.waitingIn = nil }
        // Beside the state rather than in it: a running call holds the state and hands it back.
        records[session]?.released.formUnion(apps.map(\.pid))
        // Stop the preview as soon as the app is released, before the host waits for the cursor.
        publishWorking()
        if kept.isEmpty {
            records[session]?.engineSession = EngineSession(nameTag: record.nameTag)
            continuation.yield(.released(record.engineSession))
        }
        return apps
    }

    private func note(_ step: RecentStep, app: String?, record: Record, _ session: SessionKey) {
        continuation.yield(
            .happened(RecentEntry(session: session, nameTag: record.nameTag, app: app, step: step, at: Date())))
    }

    /// Tells the live view which window the session works in, when the call showed the agent that
    /// window's app (every action does) and the session still holds the app.
    private func noteWindow(_ session: SessionKey, _ state: SessionState, before record: Record) {
        guard let focus = state.current, let shown = state.lastOutput[focus.app.pid],
            shown != record.state.lastOutput[focus.app.pid]
        else { return }
        workingIn(session, focus: focus)
    }

    /// An action in a long batch or script can use this window before the call returns its tree.
    /// An app with no window open has nothing to show; its next window is shown once it opens.
    func workingIn(_ session: SessionKey, focus: SessionState.Focus) {
        guard let window = focus.window, let working = holder(of: window), working.session == session else { return }
        continuation.yield(.workingIn(working))
    }

    /// Exact ownership for a host action such as offering to give the window to the person.
    /// Read-only observers and app-wide turns do not hold the window.
    public func holder(of window: Window) -> WorkingWindow? {
        for (session, record) in records {
            guard let hold = record.users.keys.first(where: { !$0.observation && $0.window == window }),
                let app = record.apps.first(where: { $0.pid == hold.app })
            else { continue }
            return WorkingWindow(
                session: session, agent: record.agent.name, nameTag: record.nameTag,
                app: app, window: window)
        }
        return nil
    }

    /// Carry on: the person gives the asking agent its window back. Its window-local input runs
    /// again even while they look at the window; their own next input there takes it back.
    public func carryOn(_ id: String, at now: ContinuousClock.Instant) {
        guard let ask = asks.ask(id), ask.reason == .yourWindow, ask.isOpen, let window = ask.window else { return }
        handedBack[window] = now
        finish(id, .personSaidDone, at: now)
    }

    /// When the person last gave this window back to its agent, if they did.
    public func handedBack(_ window: Window) -> ContinuousClock.Instant? {
        handedBack[window]
    }

    /// Keep it: the window is the person's. The asking session lets go of it, and of its app when
    /// it holds no other window there; its wait hears `declined_by_person`.
    public func keep(_ id: String, at now: ContinuousClock.Instant) {
        guard let ask = asks.ask(id), ask.reason == .yourWindow, ask.isOpen, let window = ask.window else { return }
        decline(id, at: now)
        handedBack[window] = nil
        records[ask.session]?.kept.insert(window)
        releaseWindow(window, in: ask.app, for: ask.session)
    }

    func releaseWindow(_ window: Window, in app: App, for session: SessionKey) {
        records[session]?.users[Hold(app: app.pid, window: window)] = nil
        if records[session]?.users.keys.contains(where: { $0.app == app.pid }) != true {
            release(session, only: [app.pid])
        } else {
            publishWorking()
        }
    }

    func yieldedToPerson(_ session: SessionKey, window: Window) {
        guard let working = holder(of: window), working.session == session else { return }
        continuation.yield(.yieldedToPerson(working))
    }

    private func publishWorking() {
        continuation.yield(.working(working))
    }

    func publishAsks() {
        continuation.yield(.asks(asks.all))
    }

    /// The name the session's cursor wears, for its asks.
    func nameTag(of session: SessionKey) -> String? {
        records[session]?.nameTag
    }

    /// The engine session its next call uses, for Front Desk's own looks between calls.
    func engineSession(of session: SessionKey) -> EngineSession? {
        records[session]?.engineSession
    }

    func agentName(of session: SessionKey) -> String? {
        records[session]?.agent.name
    }
}
