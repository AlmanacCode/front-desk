// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import ApplicationServices
import Core
import CoreGraphics
import Observation
import ServiceManagement
import Wire

/// First run, and every later visit to the switches. Three moments: Hello, the trip through
/// System Settings, and Watch it work; then the agents that are ready. What it shows is computed
/// from facts (the switches, whether the practice ran), so a relaunch or a quit at any moment
/// resumes exactly where the user was.
@MainActor
@Observable
final class Setup {
    enum Screen: Equatable {
        case hello
        case trip
        case watch
        case ready
        /// A switch turned off later is back on.
        case fixed
    }

    enum Mode: Equatable {
        /// The user opened the app for the first time.
        case firstRun
        /// An agent asked before setup was done: no Hello and no practice; the agent's own run is it.
        case forAgent
        /// A switch was turned off after setup.
        case fix
    }

    /// Where the trip is, for the switch it is on.
    enum Phase: Equatable {
        /// Setup says what macOS will show. With a time, it asks macOS by itself once the user had
        /// time to read; without one, it waits for "Turn it on".
        case announce(at: ContinuousClock.Instant?)
        /// Setup asked macOS and waits to see whether its prompt appears.
        case asking(since: ContinuousClock.Instant)
        /// macOS's own prompt is on screen.
        case prompt
        /// The prompt went away; System Settings should open next unless the user said no.
        case promptGone(at: ContinuousClock.Instant)
        /// The pane is open; the guide card sits under it.
        case settings(since: ContinuousClock.Instant)
        /// System Settings was closed before the switch was on.
        case away
        /// The switch is on and its stamp is landing.
        case stamped(at: ContinuousClock.Instant)
    }

    private(set) var screen: Screen = .hello
    private(set) var mode: Mode = .firstRun
    private(set) var current: Permission = .accessibility
    private(set) var phase: Phase = .announce(at: nil)
    private(set) var stamps: Set<Permission> = []
    /// The user dismissed macOS's prompt, so setup opened the pane itself.
    private(set) var declined = false
    /// The switch has not moved for a while: the guide card adds how to find the row.
    private(set) var stuck = false
    /// The screen switch is on, but this process keeps macOS's old answer until it restarts.
    private(set) var relaunchNeeded = false
    #if DEBUG
        /// Drawings of the last screen show every tag already printed.
        var tagsPrinted = 0
    #endif
    /// Whether the user can see the menu bar item; nil until the last screen has looked.
    private(set) var menuItemSeen: Bool?
    /// Whether the menu bar's display has a notch, for the words that say why the item is hidden.
    private(set) var menuBarNotched = false
    /// The agents found on this Mac and what setup wrote for them.
    private(set) var codexMCPEnabled = UserDefaults.standard.bool(forKey: Saved.codexMCPEnabled)
    private(set) var connections = AgentConnections.Result(agents: [], command: nil)
    private(set) var practice: PracticeRun?
    /// What the ring points at in System Settings: our row, or the + button when there is none.
    private(set) var target: SettingsRowFinder.Target?

    /// The name macOS shows in its lists: the app's own name, so the words match the row.
    let appName: String
    private let stopAll: @Sendable () -> Void
    private let supportDirectory: URL
    @ObservationIgnored private var window: SetupWindow?
    @ObservationIgnored private let card = GuideCard()
    @ObservationIgnored private let finder = SettingsRowFinder()
    @ObservationIgnored private let ring = RingOverlay()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var lastFacts = ContinuousClock.now
    @ObservationIgnored private var settingsGoneSince: ContinuousClock.Instant?
    @ObservationIgnored private var lossShown = false
    @ObservationIgnored private var activation: (any NSObjectProtocol)?
    /// Shows the Fix card for a switch that is off.
    @ObservationIgnored var showFix: @MainActor (Permission) -> Void = { _ in }
    /// The user's last key press, click or scroll anywhere, so a step setup starts itself never
    /// takes the keyboard while they type.
    @ObservationIgnored var lastInput: @MainActor () -> UserInput? = { nil }
    /// Opens Settings: the app opened by hand once set up.
    @ObservationIgnored var showSettings: @MainActor () -> Void = {}
    /// The window closed with a switch still off.
    @ObservationIgnored var closedUnfinished: @MainActor () -> Void = {}
    /// Where the menu bar item is when the user can see it, and whether its display has a notch.
    @ObservationIgnored var menuItem: @MainActor () -> (frame: NSRect?, notched: Bool) = { (nil, false) }
    @ObservationIgnored private let pointer = MenuBarPointer()

    private enum Saved {
        static let finished = "setupFinished"
        static let practiceSeen = "practiceSeen"
        static let codexMCPEnabled = "CodexMCPEnabled"
    }

    init(stopAll: @escaping @Sendable () -> Void, supportDirectory: URL, appName: String? = nil) {
        self.stopAll = stopAll
        self.supportDirectory = supportDirectory
        self.appName =
            appName ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? ProcessInfo.processInfo.processName
        card.attach { [unowned self] in GuideCardView(setup: self) }
    }

    var isFinished: Bool { finished }

    var isWindowVisible: Bool { window?.isVisible == true }

    private var finished: Bool {
        get { UserDefaults.standard.bool(forKey: Saved.finished) }
        set { UserDefaults.standard.set(newValue, forKey: Saved.finished) }
    }

    private var practiceSeen: Bool {
        get { UserDefaults.standard.bool(forKey: Saved.practiceSeen) }
        set { UserDefaults.standard.set(newValue, forKey: Saved.practiceSeen) }
    }

    // The ways in.

    /// At launch. Opened by the user before setup is done: setup. Opened by the user after: Settings.
    /// Started by an agent's command before setup: nothing yet, the first-contact card comes with its
    /// call. A switch off after setup: the Fix card, never the whole setup.
    func launched(_ launch: SetupLaunch) {
        Log.setup.notice("Setup: launched (\(String(describing: launch), privacy: .public))")
        connectAgents()
        let missing = Self.missing()
        switch launch {
        case .user where finished:
            showSettings()
        case .user, .resume:
            mode = .firstRun
            begin(launch.focus)
        case .agent, .login:
            if finished, let first = missing.first {
                lossShown = true
                showFix(first)
            } else if !finished, launch == .login {
                mode = .firstRun
                begin(.setupStep)
            }
        }
    }

    /// The user opened the app again while it runs (Finder, Spotlight, the Dock).
    func reopened() {
        Log.setup.notice("Setup: the app was opened again")
        if let window, window.isVisible {
            show(.userClick)
            return
        }
        launched(.user)
    }

    /// The menu's "Fix it": the trip for the switches that are off.
    func fix() {
        Log.setup.notice("Setup: Fix it")
        mode = .fix
        begin(.userClick)
    }

    /// Called on every sweep with the switches as the host reads them. A switch that goes off
    /// after setup shows the Fix card once, without taking the keyboard.
    func switchesChanged(_ status: [PermissionStatus]) {
        let off = status.filter { !$0.granted }
        guard finished, window?.isVisible != true else { return }
        if off.isEmpty {
            lossShown = false
        } else if !lossShown {
            lossShown = true
            showFix(off[0].permission)
        }
    }

    /// "Let's go" on the first-contact card: the trip at once, with the keyboard, since the user
    /// just clicked.
    func startForAgent() {
        Log.setup.notice("Setup: the trip, for an agent")
        mode = .forAgent
        startTrip()
        show(.userClick)
    }

    /// `computer setup`, after the user told their agent yes: the trip opens without taking the
    /// keyboard from the chat they are typing in.
    func openForAgent() {
        Log.setup.notice("Setup: opened by `computer setup`")
        mode = .forAgent
        begin(.setupStep)
    }

    // Hello.

    func letsGo() {
        startTrip()
    }

    // The trip.

    /// "Turn it on": ask macOS for the current switch.
    func turnOn() {
        ask(at: .now)
    }

    /// "Take me there": the pane again, when System Settings was closed or shows another page.
    func openPane() {
        SystemSettings.open(current)
        phase = .settings(since: .now)
    }

    /// The trip's first step waits for the user; every later one opens by itself.
    private func startTrip() {
        stamps = Set(Self.granted())
        guard let first = Permission.allCases.first(where: { !stamps.contains($0) }) else {
            afterTrip()
            return
        }
        current = first
        declined = false
        phase = .announce(at: nil)
        screen = .trip
        startLoop()
    }

    private func ask(at now: ContinuousClock.Instant) {
        SystemSettings.ask(current)
        phase = .asking(since: now)
        stuck = false
    }

    private func tick() async {
        let now = ContinuousClock.now
        let settings = SystemSettings.windowFrame()
        point(at: now, settings: settings)
        card.follow(settings, visible: cardShown, near: target?.frame)
        if now - lastFacts >= Timing.setupFacts, !isStamped {
            lastFacts = now
            if await isOn(current) {
                stamp(at: now)
                return
            }
        }
        advance(at: now, settingsOpen: settings != nil)
    }

    /// Rings our row in System Settings while the user looks for it, and follows it as the list
    /// scrolls or the window moves.
    private func point(at now: ContinuousClock.Instant, settings: NSRect?) {
        var found: SettingsRowFinder.Target?
        // Only while System Settings shows: tucked into Stage Manager's strip, its tree still
        // answers, but a ring there would circle nothing.
        if case .settings = phase, let window = settings {
            found = finder.find(appName: appName, at: now).flatMap { window.intersects($0.frame) ? $0 : nil }
        }
        if found != target { target = found }
        if let found {
            ring.show(around: found.frame)
        } else {
            ring.hide()
        }
    }

    private var isStamped: Bool {
        if case .stamped = phase { return true }
        return false
    }

    /// The guide card belongs under System Settings while the user works there.
    private var cardShown: Bool {
        switch phase {
        case .announce(let at): at != nil
        case .settings, .stamped, .prompt, .promptGone: true
        case .asking, .away: false
        }
    }

    private func advance(at now: ContinuousClock.Instant, settingsOpen: Bool) {
        switch phase {
        case .announce(let at):
            if let at, now - at >= Timing.setupAnnounce { ask(at: now) }
        case .asking(let since):
            if SystemSettings.promptShowing() {
                phase = .prompt
            } else if now - since >= Timing.setupPromptGrace {
                // macOS shows its prompt once per app; it will not come again, so open the pane.
                openPane()
            }
        case .prompt:
            if !SystemSettings.promptShowing() { phase = .promptGone(at: now) }
        case .promptGone(let at):
            if settingsOpen {
                phase = .settings(since: now)
            } else if now - at >= Timing.setupSettingsGone {
                declined = true
                openPane()
            }
        case .settings(let since):
            stuck = now - since >= Timing.setupStuck
            if settingsOpen {
                settingsGoneSince = nil
            } else if let gone = settingsGoneSince {
                if now - gone >= Timing.setupSettingsGone {
                    phase = .away
                    show(.setupStep)
                }
            } else {
                settingsGoneSince = now
            }
        case .away:
            if settingsOpen { phase = .settings(since: now) }
        case .stamped(let at):
            if now - at >= Timing.setupStampHold { next(at: now) }
        }
    }

    private func stamp(at now: ContinuousClock.Instant) {
        stamps.insert(current)
        phase = .stamped(at: now)
        ring.hide()
        finder.reset()
        target = nil
        stuck = false
        NSSound(named: "Pop")?.play()
        Log.setup.notice("Switch on: \(self.current.rawValue, privacy: .public)")
    }

    private func next(at now: ContinuousClock.Instant) {
        guard let missing = Permission.allCases.first(where: { !stamps.contains($0) }) else {
            afterTrip()
            return
        }
        current = missing
        declined = false
        phase = .announce(at: now)
    }

    /// Both stamps are in: the tag flies home. If this process cannot see the screen yet, the app
    /// reopens itself here and lands on the next screen.
    private func afterTrip() {
        card.hide()
        ring.hide()
        if relaunchNeeded {
            Log.setup.notice("Reopening so the screen switch applies")
            Relaunch.now(Bundle.main.bundleURL, arguments: [SetupLaunch.resumeArgument])
            return
        }
        if mode == .forAgent {
            // The agent's own run is the magic moment: setup steps aside, and the card under the
            // menu bar item shows the agent carrying on, with Stop.
            done()
            return
        }
        // The switch was turned on in System Settings, not here: the next screen comes up without
        // taking the keyboard from wherever the user went next.
        screen = screenAfterTrip
        show(.setupStep)
        if screen == .watch { startPractice() }
    }

    // Watch it work.

    private func startPractice() {
        let run = PracticeRun(stopAll: stopAll) { [weak self] in self?.practiceFinished() }
        practice = run
        run.start(beside: window)
    }

    private func practiceFinished() {
        practiceSeen = true
        practice = nil
        screen = .ready
        window?.settle()
    }

    /// "Skip" after a practice that failed twice.
    func skipPractice() {
        practice?.end()
        practiceFinished()
    }

    // The last screen.

    /// Looks whether the menu bar item can be seen. The first time it can (now, or once the user
    /// makes room), a tag flies from this window to it and the ring circles it.
    func lookForMenuItem() {
        let item = menuItem()
        menuBarNotched = item.notched
        let seen = item.frame != nil
        if seen, menuItemSeen != true, let frame = item.frame, let window {
            let from = window.frame
            pointer.point(from: NSPoint(x: from.maxX - 90, y: from.maxY - 36), to: frame)
        }
        if menuItemSeen != seen {
            Log.setup.notice("Menu bar item seen: \(seen, privacy: .public)")
            menuItemSeen = seen
        }
    }

    /// "Done": open at login from now on, and close. macOS announces the login item itself; the
    /// last screen said so first.
    func done() {
        finished = true
        do {
            try SMAppService.mainApp.register()
        } catch {
            Log.setup.error("Could not open at login: \(error, privacy: .public)")
        }
        window?.close()
    }

    // Facts.

    private static func granted() -> [Permission] {
        var on: [Permission] = []
        if AXIsProcessTrusted() { on.append(.accessibility) }
        if CGPreflightScreenCaptureAccess() { on.append(.screenRecording) }
        return on
    }

    static func missing() -> [Permission] {
        let on = granted()
        return Permission.allCases.filter { !on.contains($0) }
    }

    private func isOn(_ permission: Permission) async -> Bool {
        switch permission {
        case .accessibility:
            return AXIsProcessTrusted()
        case .screenRecording:
            if CGPreflightScreenCaptureAccess() { return true }
            guard await ScreenRecordingCheck.fresh() else { return false }
            relaunchNeeded = true
            return true
        }
    }

    private func connectAgents() {
        let directory = supportDirectory
        Task { [weak self] in
            guard let self else { return }
            let connections = AgentConnections(supportDirectory: directory, codexMCPEnabled: codexMCPEnabled)
            self.connections = connections.connect()
        }
    }

    func setCodexMCPEnabled(_ enabled: Bool) {
        let on = AgentConnections(supportDirectory: supportDirectory).setCodexMCP(enabled: enabled)
        if let on { connections.codexMCPOn = on }
        guard enabled || on != nil else { return }
        codexMCPEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Saved.codexMCPEnabled)
    }

    // The window.

    /// Opens setup on the screen its facts call for.
    private func begin(_ focus: SetupFocus) {
        stamps = Set(Self.granted())
        let allOn = stamps.count == Permission.allCases.count
        if allOn {
            screen = screenAfterTrip
        } else if mode != .firstRun || !stamps.isEmpty {
            startTrip()
        } else {
            screen = .hello
        }
        show(focus)
        if screen == .watch { startPractice() }
    }

    private var screenAfterTrip: Screen {
        switch mode {
        case .fix: .fixed
        case .forAgent: .ready
        case .firstRun: practiceSeen ? .ready : .watch
        }
    }

    private func show(_ focus: SetupFocus) {
        let window = self.window ?? SetupWindow(setup: self) { [weak self] in self?.closed() }
        self.window = window
        let takes = focus.takesKeyboard(lastInput: lastInput(), now: .now)
        Log.setup.notice(
            "Setup window shown on \(String(describing: self.screen), privacy: .public) (\(String(describing: focus), privacy: .public)); took the keyboard: \(takes, privacy: .public)"
        )
        window.present(activate: takes)
        startLoop()
        if activation == nil {
            // Back from System Settings: check at once rather than at the next second.
            activation = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.lastFacts = .now - Timing.setupFacts }
            }
        }
    }

    private func startLoop() {
        guard screen == .trip, loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled, self?.screen == .trip {
                await self?.tick()
                guard self?.screen == .trip else { break }
                do {
                    try await Task.sleep(for: Timing.setupTick)
                } catch {
                    return
                }
            }
            if !Task.isCancelled { self?.loop = nil }
        }
    }

    /// The user closed the window. With both switches on, setup is done even if the practice
    /// never ran; the next launch asks nothing.
    private func closed() {
        loop?.cancel()
        loop = nil
        card.hide()
        ring.hide()
        practice?.end()
        practice = nil
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        activation = nil
        if Self.missing().isEmpty {
            finished = true
        } else if mode == .forAgent {
            closedUnfinished()
        }
        window = nil
    }

    /// The fixed screen closes itself once the stamp has been seen.
    func fixedShown() {
        window?.close()
    }
}

#if DEBUG
    extension Setup {
        /// Setup held on one screen, for drawing every screen in tests: the switches themselves
        /// can only be turned on by a person.
        static func preview(
            screen: Screen, mode: Mode = .firstRun, current: Permission = .accessibility,
            phase: Phase = .announce(at: nil), stamps: Set<Permission> = [], agents: [String] = [],
            practice: PracticeRun? = nil, target: SettingsRowFinder.Target? = nil, menuItemSeen: Bool? = true,
            notched: Bool = true
        ) -> Setup {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let setup = Setup(
                stopAll: {}, supportDirectory: URL(filePath: NSTemporaryDirectory()), appName: "Front Desk")
            setup.screen = screen
            setup.mode = mode
            setup.current = current
            setup.phase = phase
            setup.stamps = stamps
            setup.practice = practice
            setup.target = target
            setup.connections = AgentConnections.Result(
                agents: agents.map {
                    AgentConnections.Agent(
                        name: $0,
                        skill: AgentConnections.skillFolder(for: $0, home: home)?.appending(path: "SKILL.md"))
                },
                command: home.appending(path: ".local/bin/computer"),
                codexConfig: agents.contains("Codex") ? home.appending(path: ".codex/config.toml") : nil)
            setup.tagsPrinted = agents.count
            setup.menuItemSeen = menuItemSeen
            setup.menuBarNotched = notched
            return setup
        }
    }
#endif
