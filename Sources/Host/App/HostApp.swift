// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import ApplicationServices
import Core
import Engine
import Wire

/// The host's lifetime: the socket, the sessions and their Stop, the activity tap, the
/// reading-and-input child and the menu bar item, from launch to quit.
@MainActor
final class HostApp: NSObject, NSApplicationDelegate {
    private let paths: HostPaths
    private let instance: SingleInstance
    private let engine: any Engine
    private let pidFile: EnginePIDFile
    private let stops: StopSwitch
    private let sessions: Sessions
    private let tap: UserActivityTap
    private let shield: FocusShield
    private let keeper: KeyboardKeeper
    private let model: HostModel
    private let hotKeys: HotKeys
    private let doctor: Doctor
    private let instructions: AppInstructions
    private let scripts: ScriptRunners
    /// The display stays on while a session holds an app.
    private let awake = KeepAwake()
    /// Stops every agent: ⌃⌘⎋ and the menu's Stop all. The marks refuse their next call at once;
    /// releasing their apps follows on the sessions actor.
    private let stopAll: @Sendable () -> Void
    private var menu: StatusMenu?
    private var setup: Setup?
    private var settings: SettingsWindow?
    /// Why this copy started, read while the event that opened the app is current.
    private var launch = SetupLaunch.user
    private var liveView: LiveView?
    private var browserLive: BrowserLiveDeck?
    private let browserDesk: BrowserDesk
    private var browserSocket: BrowserSocket?
    private var askDesk: AskDesk?
    private let askNotices = AskNotices()
    /// Nil in development builds, which have no appcast.
    private var updates: Updates?
    private let executable = Bundle.main.executableURL.map(LaunchedExecutable.init)
    private var restarting = false
    private var socket: HostSocket?
    /// Puts the person's app back in front when an app comes forward because of an agent.
    private let front: FrontKeeper
    /// On-demand off-screen virtual display for launching Electron/Chromium apps without flashing.
    private let shadowDisplay = ShadowDisplay()
    private var observers: [any NSObjectProtocol] = []
    private var selfTestFilter: Any?

    init(paths: HostPaths, instance: SingleInstance) {
        self.paths = paths
        self.instance = instance
        let executable = Bundle.main.bundleURL.appending(path: "Contents/MacOS/\(EngineLaunch.executableName)")
        let pidFile = EnginePIDFile(url: paths.enginePIDFile, executable: executable)
        self.pidFile = pidFile
        let engine = CuaDriverEngine(
            launch: EngineLaunch(
                executable: executable,
                hostBundleID: paths.bundleID,
                hostPID: ProcessInfo.processInfo.processIdentifier,
                home: paths.engineHome,
                userApplications: paths.userApplications,
                hostEnvironment: ProcessInfo.processInfo.environment),
            pidFile: pidFile)
        self.engine = engine
        let stops = StopSwitch(file: paths.stopMarks, now: .now)
        let (protection, unreadable) = Self.protection(paths.bundleID)
        let model = HostModel(protection: protection)
        self.model = model
        if unreadable { model.update(protection, unreadable: true) }
        let sessions = Sessions(
            stops: stops, protection: protection, savedIDs: SavedElementIDs(file: paths.elementIDs),
            askStart: Int.random(in: 0...0xFFF), alive: { ProcessAncestry.mayStillBeRunning($0) },
            running: { ProcessAncestry.isRunning($0) })
        self.stops = stops
        self.sessions = sessions
        let shield = FocusShield()
        self.shield = shield
        let keeper = KeyboardKeeper(
            senses: Self.senses(engine: engine, shield: shield),
            shield: shield,
            onReport: { report in
                Task { @MainActor in model.keyboard(elsewhere: !report.returned) }
                guard report.why == .personActed, !report.from.isEmpty else { return }
                Task { await sessions.pause(holding: report.from, at: .now) }
            })
        self.keeper = keeper
        front = FrontKeeper(keyboard: keeper, shield: shield)
        // The person's key press into an app an agent used means their keyboard went there.
        tap = UserActivityTap(onUserInput: { typing, target in
            keeper.personActed(typing: typing, target: target)
        })
        let browserDesk = BrowserDesk(stops: stops, caches: paths.sessionCaches)
        self.browserDesk = browserDesk
        stopAll = {
            let marks = stops.stopAll(at: .now)
            Log.sessions.notice("The user stopped all agents (\(marks.count, privacy: .public) sessions)")
            // Everything Front Desk holds goes at once: the calls in flight, browser debuggers and the keyboard.
            keeper.stop()
            Task {
                await browserDesk.detachAll()
                await sessions.stopped(marks, at: .now)
            }
        }
        hotKeys = HotKeys(stop: stopAll)
        instructions = AppInstructions(folder: Bundle.main.bundleURL.appending(path: "Contents/Resources/instructions"))
        // Read before the caches are cleared at launch: which sessions had JavaScript variables.
        scripts = ScriptRunners(
            executable: Bundle.main.bundleURL.appending(path: "Contents/Helpers/computer-use-script"), stops: stops,
            restarted: SessionCaches.marked(paths.sessionCaches, file: ScriptRunners.marker), browser: browserDesk)
        let shortcut = hotKeys.state(.stop)
        let awake = awake
        doctor = Doctor(
            engine: engine, bundleID: paths.bundleID,
            bundle: Bundle.main.bundleURL,
            safety: { [tap, keeper] in
                Doctor.safety(
                    shortcut: shortcut, tap: tap, mac: MacStatus.current(), keyboard: await keeper.state(),
                    displayAwake: await awake.isHolding, panelFocus: shield.panelFocus)
            },
            browserProfiles: { [browserDesk] in
                await browserDesk.connectedProfiles()
            })
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Sparkle's restart into a new version opens the app the way a person would; setup treats
        // it like a start by an agent, so nothing comes in front of the user's work.
        launch = Updates.restartedByUpdate() ? .agent : SetupLaunch.current()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        start()
    }

    private func start() {
        // The user opened Front Desk (agents never start it while this marker exists), so agents
        // may use it again.
        removeQuitMarker()
        pidFile.endLeftover()
        SessionCaches.removeAll(paths.sessionCaches)
        let card = SetupCard()
        let setup = Setup(supportDirectory: paths.supportDirectory)
        let gate = SetupGate(setup: setup, card: card)
        self.setup = setup
        startBrowserDesk()
        startSocket(setup: setup, access: .gate(gate))
        if socket != nil { Updates.clearMarker(paths.updatingMarker) }
        let menu = StatusMenu(
            model: model,
            actions: StatusMenu.Actions(
                stop: { [weak self] session in self?.stop(session) },
                answer: { [weak self] ask, yes in self?.askDesk?.answer(ask, yes: yes) },
                done: { [weak self] ask in self?.askDesk?.done(ask) },
                stopAll: stopAll,
                fix: { setup.fix() },
                resume: { setup.reopened() },
                enableScreen: { setup.enableScreen() },
                screenDisabled: { setup.limited },
                unfinished: { !setup.isFinished },
                settings: { [weak self] in self?.settings?.show() },
                copyReport: { [weak self] in self?.copyReport() },
                quit: { [weak self] in self?.quitByUser() }))
        self.menu = menu
        let settings = SettingsWindow(
            model: model, setup: setup,
            actions: SettingsWindow.Actions(
                fix: { setup.fix() },
                setKeptOut: { [weak self] id, keptOut in self?.setKeptOut(id, keptOut) },
                addApp: { [weak self] in self?.addKeptOutApp() },
                removeApp: { [weak self] bundleID in self?.removeKeptOutApp(bundleID) },
                copyReport: { [weak self] in self?.copyReport() },
                allowNotifications: { [weak self] in self?.askNotices.requestPermission() },
                setShadowDisplay: { [weak self] enabled in self?.shadowDisplay.setEnabled(enabled) },
                tearDownShadowDisplay: { [weak self] in self?.shadowDisplay.tearDown() },
                isShadowDisplayActive: { [weak self] in self?.shadowDisplay.isActive ?? false },
                canCheckForUpdates: { [weak self] in self?.updates?.canCheck ?? false },
                checkForUpdates: { [weak self] in self?.updates?.checkNow() },
                remove: { [paths, stopAll] in
                    stopAll()
                    return Removal(paths: paths, bundle: Bundle.main.bundleURL).run()
                },
                quit: { NSApplication.shared.terminate(nil) }))
        self.settings = settings
        card.anchor = { [weak menu] in menu?.seenFrame }
        card.changed = { [model, card] in model.cardWaiting(card.needsYou) }
        card.actions = SetupCard.Actions(
            letsGo: { gate.letsGo() },
            notNow: { gate.declined() },
            stop: { [weak self] session in self?.stop(session) },
            fix: {
                card.hide()
                setup.fix()
            },
            resume: {
                card.hide()
                setup.reopened()
            })
        model.onChange = { [weak menu, model, card] in
            menu?.showGlyph()
            card.working(model.working)
        }
        setup.showSettings = { settings.show() }
        setup.canRestart = { [model] in model.working.isEmpty }
        setup.changed = { [weak self, weak setup] in
            self?.liveView?.screenAccess = self?.showsLiveView == true && setup?.decision.allowsScreen == true
            self?.offerUpdate()
        }
        setup.closedUnfinished = { gate.declined() }
        setup.menuItem = { [weak menu] in (menu?.seenFrame, menu?.notched ?? false) }
        setup.readBrowsers = { [browserDesk] in await browserDesk.connectedProfiles() }
        observers.append(
            NotificationCenter.default.addObserver(forName: HotKeys.menuPressed, object: nil, queue: .main) {
                [weak menu] _ in
                MainActor.assumeIsolated { menu?.open() }
            })
        setup.launched(launch)
        if setup.isFinished && setup.decision.allowsApps { setup.connectAgents() }
        if launch == .resume, MacStatus.current().screen == .unlocked { card.show(.resume) }
        let liveView = LiveView(stop: { [weak self] session in self?.stop(session) })
        liveView.screenAccess = showsLiveView && setup.decision.allowsScreen
        self.liveView = liveView
        front.start()
        let askDesk = AskDesk(sessions: sessions, liveView: liveView, notices: askNotices, front: front)
        self.askDesk = askDesk
        updates = Updates.start(paths: paths)
        watchActivity()
        refreshSwitches(at: .now)
        Task { [weak self, model, sessions, engine, liveView, askDesk] in
            for await event in sessions.events {
                if case .released(let session) = event { await engine.endCursor(session) }
                model.apply(event)
                liveView.apply(event)
                if case .asks(let asks) = event { askDesk.apply(asks) }
                if case .working = event {
                    self?.offerUpdate()
                    self?.awake.working(!model.working.isEmpty)
                }
            }
        }
        Task { [weak self, sessions, scripts] in
            var nextMaintenance = ContinuousClock.now + Timing.maintenanceSweep
            var nextSwitchCheck = ContinuousClock.now + Timing.idleSweep
            while !Task.isCancelled {
                let now = ContinuousClock.now
                await sessions.sweep(at: now)
                // The menu asked the person to click their own window: it stops asking once they have.
                if let model = self?.model, model.keyboardElsewhere, let keeper = self?.keeper {
                    model.keyboard(elsewhere: await keeper.state() == .elsewhere)
                }
                if now >= nextSwitchCheck {
                    self?.refreshSwitches(at: now)
                    self?.restartIfReplaced()
                    nextSwitchCheck = now + Timing.idleSweep
                }
                if now >= nextMaintenance {
                    await scripts.sweep(at: now)
                    if let caches = self?.paths.sessionCaches { SessionCaches.prune(caches) }
                    self?.shadowDisplay.pruneIfIdle()
                    nextMaintenance = now + Timing.maintenanceSweep
                }
                let interval = self?.model.working.isEmpty == false ? Timing.sweep : Timing.idleSweep
                do {
                    try await ContinuousClock().sleep(until: now + interval, tolerance: interval / 10)
                } catch {
                    return
                }
            }
        }
    }

    // The CLI uses a quiet new-instance launch and cannot send a reopen to this host.
    // Handle the user's reopen even when AppKit has not activated an accessory app yet.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        setup?.reopened()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        shield.end()
        shadowDisplay.tearDown()
        let browser = browserDesk
        Task { [engine, keeper, browser] in
            // The keyboard is the person's before Front Desk goes, wherever an input left it.
            await browser.detachAll()
            let focus = await keeper.now()
            if !focus.isWithFront { _ = await keeper.giveBack(to: focus, .stop) }
            await engine.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Keeps the activity tap and the menu glyph in line with the switches. Runs every sweep, after
    /// the sessions released idle apps and lifted Stops whose agent went quiet.
    private func refreshSwitches(at now: ContinuousClock.Instant) {
        let trusted = AXIsProcessTrusted()
        tap.refresh(trusted: trusted, at: now)
        shield.refresh(trusted: trusted)
        let switches = Permissions.status()
        model.update(switches)
        liveView?.screenAccess = showsLiveView && setup?.decision.allowsScreen == true
    }

    /// Standalone Front Desk shows the floating corner Live View; carried helpers (Almanac) suppress it.
    private var showsLiveView: Bool {
        let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL
        return InstalledApp.carrier(of: bundle) == bundle
    }

    /// A downloaded update installs only once no agent holds an app.
    private func offerUpdate() {
        updates?.agentsWorking(!model.working.isEmpty || setup?.holdsUpdate == true)
    }

    /// The app that carries this one updated both. The new copy takes over once no agent holds an app
    /// and setup is not on screen, as quietly as a start by an agent.
    private func restartIfReplaced() {
        guard !restarting, model.working.isEmpty, setup?.holdsUpdate != true, executable?.isReplaced == true else {
            return
        }
        Log.ui.notice("The app was replaced on disk; restarting into the new copy")
        restarting = Relaunch.now(Bundle.main.bundleURL, arguments: [LaunchArgument.forAgent])
    }

    /// The kept-out apps: built in, the defaults, and the user's saved changes to them. Our own
    /// release, development and carried builds are all kept out, whichever is running.
    private static func protection(_ bundleID: String) -> (ProtectedApps, unreadable: Bool) {
        let own: Set<String> = [
            bundleID, "com.usealmanac.computeruse", "com.usealmanac.computeruse.dev",
            "com.usealmanac.computeruse.desktop",
        ]
        switch KeepOutStore.load(bundleID: bundleID) {
        case .defaults: return (ProtectedApps(ownBundleIDs: own), false)
        case .choices(let choices): return (ProtectedApps(ownBundleIDs: own, choices: choices), false)
        case .unreadable: return (ProtectedApps(ownBundleIDs: own), true)
        }
    }

    private func setKeptOut(_ listingID: String, _ keptOut: Bool) {
        var protection = model.protection
        if keptOut { protection.keepOut(listingID) } else { protection.allow(listingID) }
        apply(protection)
    }

    /// Asks the user for an app in a standard Open panel; the host comes forward for it, since
    /// the user asked for it from the menu.
    private func addKeptOutApp() {
        let panel = NSOpenPanel()
        panel.title = "Keep agents out of an app"
        panel.prompt = "Keep Out"
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(filePath: "/Applications")
        NSApplication.shared.activate()
        guard panel.runModal() == .OK, let url = panel.url, let bundleID = Bundle(url: url)?.bundleIdentifier else {
            return
        }
        var protection = model.protection
        protection.add(
            ProtectedApps.ChosenApp(
                bundleID: bundleID, name: FileManager.default.displayName(atPath: url.path(percentEncoded: false))))
        apply(protection)
    }

    private func removeKeptOutApp(_ bundleID: String) {
        var protection = model.protection
        protection.remove(chosen: bundleID)
        apply(protection)
    }

    /// Saves first: a choice the keychain refused still holds until the host restarts, and the
    /// menu says the saved choices could not be read once it has.
    private func apply(_ protection: ProtectedApps) {
        let saved = KeepOutStore.save(protection.choices, bundleID: paths.bundleID)
        model.update(protection, unreadable: !saved)
        Task { [sessions] in await sessions.protect(protection) }
    }

    private func stop(_ session: SessionKey) {
        let mark = stops.stop(session, at: .now)
        // Other agents' calls keep running; the screen and the keyboard are the person's again.
        keeper.release()
        Log.sessions.notice("The user stopped one agent")
        let browser = browserDesk
        Task { [sessions, browser] in
            await browser.release(session: session)
            await sessions.stopped([mark], at: .now)
        }
    }

    /// The activity tap replaces itself whenever an Accessibility switch changes, and its test key
    /// press never reaches the rest of the host.
    private func watchActivity() {
        // Posted by macOS when an Accessibility switch changes. The sweep also checks in case
        // macOS skips the notification, and catches changes to Screen Recording.
        let changed = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self, tap, shield] _ in
            tap.end()
            shield.end()
            MainActor.assumeIsolated {
                self?.setup?.permissionChanged(.accessibility)
                self?.refreshSwitches(at: .now)
            }
        }
        observers.append(changed)
        selfTestFilter = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            event.cgEvent?.getIntegerValueField(.eventSourceUserData) == UserActivityTap.selfTestMarker ? nil : event
        }
    }

    /// What the keyboard keeper reads and does on this Mac.
    private static func senses(engine: any Engine, shield: FocusShield) -> KeyboardKeeper.Senses {
        KeyboardKeeper.Senses(
            read: { KeyboardReading.now() },
            activate: { pid in
                // Without "all windows": only the app's key window comes forward, and it takes the
                // keyboard back from a panel that held it while the app stayed in front.
                shield.withUpdatesDisabled {
                    _ = NSRunningApplication(processIdentifier: pid)?.activate(options: [])
                }
            },
            throughEngine: { pid, window in
                do {
                    try await engine.giveKeyboardBack(
                        to: pid, window: window, deadline: Deadline(fromNow: Timing.keyboardGiveBack))
                } catch {
                    Log.ui.error("Could not give the keyboard back: \(String(describing: error), privacy: .public)")
                }
            },
            cancelEngine: { _ = await engine.cancelInFlight() },
            responsible: { ProcessAncestry.responsibleProcess($0) },
            readsKeyFocus: KeyboardReading.readsKeyFocus)
    }

    private func copyReport() {
        var doctor = doctor
        doctor.facts = { [weak setup] in await setup?.facts }
        Task { [doctor] in
            let report = await doctor.report(deadline: Deadline(fromNow: Timing.engineStart))
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(report.output, forType: .string)
        }
    }

    private func startBrowserDesk() {
        let bridge = Bundle.main.bundleURL.appending(path: "Contents/Helpers/\(BrowserIdentity.bridgeExecutableName)")
        let registered = BrowserManifests.register(
            bridgeExecutable: bridge, development: paths.bundleID.hasSuffix(".dev"))
        if !registered.isEmpty {
            Log.ui.info(
                "Registered browser native host for: \(registered.joined(separator: ", "), privacy: .public)")
        }
        let desk = browserDesk
        let deck = BrowserLiveDeck(
            stop: { [weak self] session in self?.stop(session) },
            focus: { profileID, tabID in
                Task { await desk.focusTab(profileID: profileID, tabID: tabID) }
            })
        browserLive = deck
        Task {
            await desk.setLiveHandlers(
                onFrame: { frame in
                    Task { @MainActor in deck.show(frame) }
                },
                onEnded: { session in
                    Task { @MainActor in deck.dismiss(session) }
                })
        }
        do {
            let sock = try BrowserSocket(socketURL: paths.browserSocket)
            sock.acceptForever { client in
                Task { await desk.serve(client) }
            }
            browserSocket = sock
        } catch {
            Log.socket.error("Browser bridge socket unavailable: \(error.description, privacy: .public)")
        }
    }

    private func startSocket(setup: Setup, access: SetupAccess) {
        do {
            let socket = try HostSocket(paths: paths)
            var doctor = doctor
            doctor.facts = { await setup.facts }
            let sessions = sessions
            let engine = engine
            var mac = HostMac.access(
                tap: tap, keeper: keeper,
                opening: AppOpening(store: paths.opensInFront, front: front, shadow: shadowDisplay))
            mac.screenProblem = { await setup.screenProblem }
            let instructions = instructions
            let scripts = scripts
            let caches = paths.sessionCaches
            let callers = VerifiedCallers()
            let browser = browserDesk
            socket.acceptForever { [mac, doctor, browser] client in
                Task {
                    await ClientConnection(
                        client: client, doctor: doctor, sessions: sessions, engine: engine, mac: mac,
                        instructions: instructions, scripts: scripts, setup: access, caches: caches, callers: callers,
                        browser: browser
                    ).serve()
                }
            }
            self.socket = socket
        } catch {
            Log.socket.fault("Agents cannot connect: \(error.description, privacy: .public)")
        }
    }

    /// Quitting from the menu is the user's off switch: agents get `user_stopped` and the CLI does
    /// not start Front Desk again until the user opens it.
    private func quitByUser() {
        FileManager.default.createFile(atPath: paths.quitMarker.path(percentEncoded: false), contents: Data())
        NSApplication.shared.terminate(nil)
    }

    private func removeQuitMarker() {
        do {
            try FileManager.default.removeItem(at: paths.quitMarker)
        } catch CocoaError.fileNoSuchFile {
            return
        } catch {
            Log.ui.error("Could not clear the quit marker: \(error, privacy: .public)")
        }
    }
}
