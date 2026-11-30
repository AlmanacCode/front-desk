// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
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
        case move
        case hello
        case trip
        case watch
        case ready
        /// A switch turned off later is back on.
        case fixed
    }

    enum Mode: String {
        /// The user opened the app for the first time.
        case firstRun
        /// An agent asked before setup was done: no Hello and no practice; the agent's own run is it.
        case forAgent
        /// A switch was turned off after setup.
        case fix
    }

    /// Where the trip is, for the switch it is on.
    enum Phase: Equatable {
        /// Setup explains the current switch and waits for a deliberate action.
        case announce(at: ContinuousClock.Instant?)
        /// Setup asked macOS and waits to see whether its prompt appears.
        case asking(since: ContinuousClock.Instant)
        /// macOS's own prompt is on screen.
        case prompt
        /// A prompt that went away leaves the manual Settings route available.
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
    private(set) var stuck = false
    private(set) var needsReopen = false
    private(set) var checkingScreen = false
    private(set) var captureFailed = false
    private var capturePath = UserDefaults.standard.string(forKey: Saved.capturePath)
    var canTryScreen: Bool {
        ScreenAccessCheck.needsConsent && Permissions.live(.screenRecording) && capturePath != appPath
    }
    private(set) var copies: [AppLocation.Copy] = []
    private(set) var screenLater = UserDefaults.standard.bool(forKey: Saved.screenLater)
    private(set) var practiceOutcome = UserDefaults.standard.string(forKey: Saved.practiceOutcome)
    private var fresh: [Permission: Bool] = [:]
    private var attempted: Set<Permission> = []
    private var acknowledged: Set<Permission> = []
    private var pendingProbes: Set<Permission> = []
    private var probing = false
    private var restartPending = false
    private var installed = InstalledApp.isAllowed(Bundle.main.bundleURL)
    var screenProblem: Problem? { decision.allowsScreen ? nil : .screenAccessOff }
    let appPath = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
    var holdsUpdate: Bool { isWindowVisible && (screen == .trip || screen == .watch) }
    var limited: Bool { !decision.allowsScreen }
    private var loginStatusChanged = false
    var loginEnabled: Bool {
        _ = loginStatusChanged
        return SMAppService.mainApp.status == .enabled
    }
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
    private let supportDirectory: URL
    @ObservationIgnored private var window: SetupWindow?
    @ObservationIgnored private let card = GuideCard()
    @ObservationIgnored private let finder = SettingsRowFinder()
    @ObservationIgnored private let ring = RingOverlay()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var lastFacts = ContinuousClock.now
    @ObservationIgnored private var settingsGoneSince: ContinuousClock.Instant?
    @ObservationIgnored private var activation: (any NSObjectProtocol)?
    @ObservationIgnored var canRestart: @MainActor () -> Bool = { true }
    @ObservationIgnored var changed: @MainActor () -> Void = {}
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
        static let practiceOutcome = "practiceOutcome"
        static let capturePath = "setupScreenCapturePath"
        static let screenLater = "setupScreenLater"
        static let restart = "setupPermissionRestart"
        static let codexMCPEnabled = "CodexMCPEnabled"
    }

    init(supportDirectory: URL, appName: String? = nil) {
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

    var decision: SetupDecision {
        SetupDecision(facts)
    }

    var facts: SetupDecision.Facts {
        .init(
            installed: installed,
            live: Dictionary(uniqueKeysWithValues: Permissions.status().map { ($0.permission, $0.granted) }),
            fresh: fresh, attempted: attempted, acknowledged: acknowledged, screenLater: screenLater,
            capturePending: canTryScreen)
    }

    private var restartIdentity: String {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        return appPath + "|" + build
    }

    func launched(_ launch: SetupLaunch) {
        Log.setup.notice("Setup: launched (\(String(describing: launch), privacy: .public))")
        // A restart carries its purpose and budget through to the new host. No window is
        // created until a deliberate open. A normal OS reopen can also consume the marker.
        if let marker = UserDefaults.standard.dictionary(forKey: Saved.restart),
            marker["identity"] as? String == restartIdentity,
            let raw = marker["permission"] as? String, let permission = Permission(rawValue: raw)
        {
            attempted.insert(permission)
            if let rawMode = marker["mode"] as? String, let mode = Mode(rawValue: rawMode) { self.mode = mode }
        }
        UserDefaults.standard.removeObject(forKey: Saved.restart)
        if launch.focus == .userClick { reopened() }
    }

    func reopened() {
        Log.setup.notice("Setup: the app was opened again")
        if window != nil {
            show()
        } else if finished && decision.step == .finish {
            showSettings()
        } else {
            begin(welcome: mode == .firstRun && !finished)
        }
    }

    func fix() {
        if finished && !decision.allowsApps { mode = .fix }
        begin(welcome: false)
    }

    func enableScreen() {
        screenLater = false
        capturePath = nil
        UserDefaults.standard.removeObject(forKey: Saved.capturePath)
        fresh.removeValue(forKey: .screenRecording)
        UserDefaults.standard.set(false, forKey: Saved.screenLater)
        if finished { mode = .fix }
        begin(welcome: false)
    }

    func startForAgent() {
        mode = finished ? .fix : .forAgent
        begin(welcome: false)
    }

    func letsGo() { startTrip() }

    func notNow() {
        closedUnfinished()
        window?.close()
    }

    func turnOn() {
        SystemSettings.ask(current)
        phase = .asking(since: .now)
    }

    func openPane() {
        SystemSettings.open(current)
        phase = .settings(since: .now)
        pendingProbes.insert(current)
    }

    func confirmedGrant() {
        acknowledged.insert(current)
        stuck = true
        copies = AppLocation.otherCopies()
        pendingProbes.insert(current)
        lastFacts = .now - Timing.setupFacts
    }

    func tryScreenAccess() async {
        guard !checkingScreen, let window else { return }
        checkingScreen = true
        defer { checkingScreen = false }
        let allowed = await ScreenAccessCheck.tryWindow(window.number)
        guard self.window === window, !screenLater, current == .screenRecording else { return }
        captureFailed = !allowed
        if allowed {
            capturePath = appPath
            UserDefaults.standard.set(appPath, forKey: Saved.capturePath)
            startTrip()
        }
    }

    func continueWithoutScreen() {
        screenLater = true
        UserDefaults.standard.set(true, forKey: Saved.screenLater)
        startTrip()
    }

    func manualReopen() {
        if !Relaunch.now(Bundle.main.bundleURL, arguments: [SetupLaunch.resumeArgument]) {
            needsReopen = true
        }
    }

    func permissionChanged(_ permission: Permission? = nil) {
        pendingProbes.insert(permission ?? current)
        lastFacts = .now - Timing.setupFacts
    }

    private func startTrip() {
        apply(decision)
        startLoop()
    }

    private func tick() async {
        let now = ContinuousClock.now
        if now - lastFacts >= Timing.setupFacts {
            lastFacts = now
            if !probing, !checkingScreen, let permission = Permission.allCases.first(where: pendingProbes.contains) {
                pendingProbes.remove(permission)
                probing = true
                let answer = await PermissionProbe.fresh(permission)
                guard !Task.isCancelled else {
                    probing = false
                    return
                }
                fresh[permission] = answer
                probing = false
            }
            apply(decision)
            guard screen == .trip else { return }
        }
        let settings = SystemSettings.windowFrame()
        advance(at: now, settingsOpen: settings != nil)
        point(at: now, settings: settings)
        card.follow(settings, visible: cardShown, near: target?.frame)
    }

    private func apply(_ decision: SetupDecision) {
        stamps = []
        if decision.allowsApps { stamps.insert(.accessibility) }
        if decision.allowsScreen { stamps.insert(.screenRecording) }
        switch decision.step {
        case .move: screen = .move
        case .permission(let permission), .repair(let permission):
            setStep(permission)
            needsReopen = false
        case .reopen(let permission):
            setStep(permission)
            needsReopen = true
        case .restart(let permission):
            setStep(permission)
            guard !restartPending else { return }
            attempted.insert(permission)
            needsReopen = true
            guard canRestart() else { return }
            restartPending = true
            UserDefaults.standard.set(
                ["identity": restartIdentity, "permission": permission.rawValue, "mode": mode.rawValue],
                forKey: Saved.restart)
            if !Relaunch.now(Bundle.main.bundleURL, arguments: [SetupLaunch.resumeArgument]) {
                UserDefaults.standard.removeObject(forKey: Saved.restart)
                restartPending = false
            }
        case .finish:
            afterTrip()
        }
    }

    private func setStep(_ permission: Permission) {
        if screen != .trip || current != permission {
            phase = .announce(at: nil)
            stuck = false
            settingsGoneSince = nil
            finder.reset()
        }
        current = permission
        screen = .trip
    }

    /// Rings our row in System Settings while the user looks for it, and follows it as the list
    /// scrolls or the window moves.
    private func point(at now: ContinuousClock.Instant, settings: NSRect?) {
        var found: SettingsRowFinder.Target?
        // Only while System Settings shows: tucked into Stage Manager's strip, its tree still
        // answers, but a ring there would circle nothing.
        if case .settings = phase, let window = settings, copies.isEmpty {
            found = finder.find(appName: appName, permission: current, at: now).flatMap {
                window.intersects($0.frame) ? $0 : nil
            }
        }
        if settings == nil { finder.reset() }
        if found != target { target = found }
        if let found {
            ring.show(around: found.frame)
        } else {
            ring.hide()
        }
    }

    private var cardShown: Bool {
        if case .settings = phase { return true }
        return false
    }

    private func advance(at now: ContinuousClock.Instant, settingsOpen: Bool) {
        switch phase {
        case .asking(let since):
            if SystemSettings.promptShowing() {
                phase = .prompt
            } else if now - since >= Timing.setupPromptGrace {
                phase = .away
            }
        case .prompt, .promptGone:
            if !SystemSettings.promptShowing() {
                phase = settingsOpen ? .settings(since: now) : .away
                pendingProbes.insert(current)
            }
        case .settings(let since):
            if !stuck && !(current == .screenRecording && canTryScreen) && now - since >= Timing.setupStuck {
                confirmedGrant()
            }
            if settingsOpen {
                settingsGoneSince = nil
            } else if let gone = settingsGoneSince {
                if now - gone >= Timing.setupSettingsGone {
                    phase = .away
                    pendingProbes.insert(current)
                }
            } else {
                settingsGoneSince = now
            }
        case .announce, .away, .stamped: break
        }
    }

    private func afterTrip() {
        card.hide()
        ring.hide()
        screen = screenAfterTrip
        window?.settle()
        if screen == .ready { connectAgents() }
        changed()
    }

    // Watch it work.

    func startPractice() {
        let run = PracticeRun { [weak self] in self?.practiceFinished() }
        practice = run
        run.start(beside: window)
    }

    private func practiceFinished() {
        completePractice("completed")
    }

    /// The person can skip practice at any point.
    func skipPractice() {
        completePractice("skipped")
    }

    private func completePractice(_ outcome: String) {
        practice?.end()
        practice = nil
        practiceOutcome = outcome
        UserDefaults.standard.set(outcome, forKey: Saved.practiceOutcome)
        startTrip()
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

    func done() {
        guard decision.step == .finish else {
            startTrip()
            return
        }
        finished = true
        window?.close()
    }

    func openAtLogin() {
        do {
            try SMAppService.mainApp.register()
        } catch {
            Log.setup.error("Could not open at login: \(error, privacy: .public)")
        }
        loginAttempted = true
        loginStatusChanged.toggle()
    }

    private(set) var loginAttempted = false

    func connectAgents() {
        guard installed, decision.allowsApps else { return }
        connections = AgentConnections(supportDirectory: supportDirectory, codexMCPEnabled: codexMCPEnabled).connect()
    }

    func connectChrome() {
        guard installed, decision.allowsApps, isFinished else { return }
        AgentConnections(supportDirectory: supportDirectory).connectChrome()
    }

    func setCodexMCPEnabled(_ enabled: Bool) {
        let on = AgentConnections(supportDirectory: supportDirectory).setCodexMCP(enabled: enabled)
        if let on { connections.codexMCPOn = on }
        guard enabled || on != nil else { return }
        codexMCPEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Saved.codexMCPEnabled)
    }

    // The window.

    private func begin(welcome: Bool) {
        copies = installed ? AppLocation.otherCopies() : []
        if welcome, decision.step == .permission(.accessibility), !Permissions.live(.screenRecording) {
            screen = .hello
        } else {
            startTrip()
        }
        show()
    }

    private var screenAfterTrip: Screen {
        switch mode {
        case .fix: finished ? .fixed : .ready
        case .forAgent: .ready
        case .firstRun:
            practiceOutcome != nil || UserDefaults.standard.bool(forKey: Saved.practiceSeen) ? .ready : .watch
        }
    }

    private func show() {
        let window = self.window ?? SetupWindow(setup: self) { [weak self] in self?.closed() }
        self.window = window
        window.present()
        startLoop()
        changed()
        if activation == nil {
            activation = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                let application = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard application?.processIdentifier == ProcessInfo.processInfo.processIdentifier else { return }
                MainActor.assumeIsolated { self?.permissionChanged() }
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

    /// Closing preserves progress without finishing.
    private func closed() {
        loop?.cancel()
        loop = nil
        card.hide()
        ring.hide()
        practice?.end()
        practice = nil
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        activation = nil
        if !finished && mode == .forAgent && !decision.allowsApps {
            closedUnfinished()
        }
        window = nil
        changed()
    }

    /// The fixed screen closes itself once the stamp has been seen.
    func fixedShown() {
        mode = .firstRun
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
                supportDirectory: URL(filePath: NSTemporaryDirectory()), appName: "Front Desk")
            setup.installed = true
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
