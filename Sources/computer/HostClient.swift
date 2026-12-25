// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
import Foundation
import Wire

/// The CLI's side of the socket: finds the host this CLI was installed with, starts it through
/// LaunchServices when it is not running, says `hello`, and sends requests. Stateless: every run
/// of `computer` opens one connection and closes it.
struct HostClient {
    let app: AppInstall
    let deadline: Deadline
    let shell: AgentShell

    /// Connects and says `hello`. Starts Front Desk if needed, unless the user quit it.
    func connect() async -> Result<HostConnection, Problem> {
        let started = CLITrace.now()
        // Even a background open can make Gatekeeper present consent for a download.
        guard InstalledApp.isAllowed(app.bundle) else {
            return .failure(
                Problem(
                    .permissionMissing,
                    detail: "\(Product.name) is at \(InstalledApp.carrier(of: app.bundle).path). "
                        + InstalledApp.moveInstruction))
        }
        let paths = HostPaths(bundleID: app.bundleID)
        guard let address = UnixSocketAddress(paths.socket) else {
            return .failure(
                Problem(
                    .computerNotRunning,
                    detail:
                        "The socket path is too long at \(paths.socket.path). Use \(Product.name) from an account with a shorter home path."
                ))
        }

        var launchLock: Int32?
        defer { if let launchLock { close(launchLock) } }
        var preparedLaunch = false
        var launched = false
        var attempt = 0
        var installDeadline: Deadline?
        while true {
            guard !FileManager.default.fileExists(atPath: paths.quitMarker.path(percentEncoded: false)) else {
                return .failure(Self.userQuit)
            }
            let updating = Self.updateInProgress(paths.updatingMarker)
            if updating {
                installDeadline = installDeadline ?? min(deadline, Deadline(fromNow: Timing.updateWait))
            } else {
                installDeadline = nil
                switch HostConnection.open(address) {
                case .connected(let connection):
                    let opened = CLITrace.now()
                    let result = greet(connection)
                    if CLITrace.enabled {
                        let socket = CLITrace.microseconds(since: started, until: opened)
                        let hello = CLITrace.microseconds(since: opened, until: CLITrace.now())
                        CLITrace.emit("socket-setup \(socket) us; hello \(hello) us")
                    }
                    return result
                case .refusedBySandbox:
                    return .failure(sandboxBlocked)
                case .notListening:
                    if !preparedLaunch {
                        preparedLaunch = true
                        launchLock = Self.launchLock(paths)
                    }
                    if !launched, let launchLock, flock(launchLock, LOCK_EX | LOCK_NB) == 0 {
                        if !hostHasLock(paths),
                            !Self.updateInProgress(paths.updatingMarker)
                        {
                            launched = true
                            guard launchHost() else { return .failure(Self.notRunning) }
                        }
                    }
                }
            }
            let delay = Timing.connectRetryDelay(afterAttempt: attempt)
            attempt += 1
            guard delay < (installDeadline ?? deadline).remaining else {
                return .failure(updating ? Self.updating : Self.notRunning)
            }
            do {
                try await Task.sleep(for: delay)
            } catch {
                return .failure(updating ? Self.updating : Self.notRunning)
            }
        }
    }

    /// A crashed updater may leave the marker behind. Ignore it once it has outlived
    /// the install window; the host or a new install owns any change to the marker.
    static func updateInProgress(_ marker: URL) -> Bool {
        var info = stat()
        guard lstat(marker.path(percentEncoded: false), &info) == 0 else { return false }
        let modifiedAt = Double(info.st_mtimespec.tv_sec)
        return Date().timeIntervalSince1970 - modifiedAt < Timing.abandonedUpdate.timeInterval
    }

    private func greet(_ connection: HostConnection) -> Result<HostConnection, Problem> {
        let hello = Hello(
            client: Software(name: "computer", version: ProductVersion.current),
            bundlePath: app.bundle.resolvingSymlinksInPath().path)
        return connection.call(.hello(hello), expecting: HelloReply.self, deadline: deadline).map { _ in connection }
    }

    /// Opens the app this CLI belongs to, in the background, through LaunchServices. Never as a
    /// child of this process: macOS would then hold the agent's app responsible for the host's
    /// permissions, and the host would die with the agent's shell.
    private func launchHost() -> Bool {
        let open = Process()
        open.executableURL = URL(filePath: "/usr/bin/open")
        // The flag tells setup an agent is waiting, so it shows without taking the keyboard.
        open.arguments = ["-g", "-n", "-a", app.bundle.path(percentEncoded: false), "--args", LaunchArgument.forAgent]
        do {
            try open.run()
        } catch {
            return false
        }
        open.waitUntilExit()
        return open.terminationStatus == 0
    }

    // Concurrent CLI starts share a launch lock until the socket answers. They never
    // send a reopen event to the running host, even during a Finder or update startup.
    private static func launchLock(_ paths: HostPaths) -> Int32? {
        do {
            try FileManager.default.createDirectory(
                at: paths.supportDirectory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        } catch {
            return nil
        }
        let file = paths.supportDirectory.appending(path: "launch.lock").path
        let descriptor = open(file, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        return descriptor >= 0 ? descriptor : nil
    }

    private func hostHasLock(_ paths: HostPaths) -> Bool {
        let descriptor = open(paths.lock.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        return flock(descriptor, LOCK_EX | LOCK_NB) != 0
    }

    private var sandboxBlocked: Problem {
        let detail =
            switch shell {
            case .codex:
                "Codex's sandbox blocked the connection to `computer`, so nothing ran. Run the same command "
                    + "with `sandbox_permissions: \"require_escalated\"`, and do the same for later `computer` commands."
            case .claudeCode, .antigravity, .other:
                "This shell's sandbox blocked the connection to `computer`, so nothing ran. Run the same command "
                    + "outside the sandbox, or tell the user it is blocked."
            }
        return Problem(.sandboxBlocked, detail: detail)
    }

    /// A `computer` copied out of the app (or built with `swift build`) has no app to talk to.
    static var notInsideApp: Problem {
        Problem(
            .computerNotRunning,
            detail: "This `computer` is not inside \(Product.name).app, so it cannot find \(Product.name). "
                + "Run the `computer` that \(Product.name) installed.")
    }

    static var notRunning: Problem {
        Problem(
            .computerNotRunning,
            detail: "\(Product.name) is not running and did not start, so nothing ran. "
                + "Run `computer doctor` and tell the user what it says.")
    }

    private static var updating: Problem {
        Problem(
            .computerUpdating,
            detail: "\(Product.name) is updating, so nothing ran. Run the command again after \(Product.name) reopens.")
    }

    static var userQuit: Problem {
        Problem(
            .userStopped,
            detail: "The user turned \(Product.name) off, so nothing ran. Tell them what you finished; "
                + "they can open \(Product.name) again if they want you to continue.")
    }
}
