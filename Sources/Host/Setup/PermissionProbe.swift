// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Darwin
import Dispatch
import Foundation
import Wire

/// The exact host executable checks its own grant in a new process, without starting AppKit.
enum PermissionProbe {
    static let argument = "--permission-check"

    static func fresh(_ permission: Permission) async -> Bool? {
        switch permission {
        case .accessibility: await accessibility()
        case .screenRecording: await screenRecording()
        }
    }

    // LaunchServices gives the probe its own TCC attribution. The same executable
    // invoked directly can report a trusted launcher's grant instead of the app's.
    private static func accessibility() async -> Bool? {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appending(path: "front-desk-permission-\(UUID())")
        do {
            try files.createDirectory(
                at: directory, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
        } catch {
            return nil
        }
        defer {
            do { try files.removeItem(at: directory) } catch {
                Log.setup.error("Could not remove the permission check directory")
            }
        }
        let result = directory.appending(path: "result")
        let open = Process()
        open.executableURL = URL(filePath: "/usr/bin/open")
        open.arguments = [
            "-g", "-n", "-a", Bundle.main.bundleURL.path, "-o", result.path,
            "--args", argument, Permission.accessibility.rawValue,
        ]
        do {
            try open.run()
        } catch {
            return nil
        }
        let deadline = ContinuousClock.now + Timing.permissionProbeLimit
        while ContinuousClock.now < deadline {
            if !open.isRunning, open.terminationStatus != 0 { return nil }
            if let bytes = try? Data(contentsOf: result) {
                if bytes == Data("granted\n".utf8) { return true }
                if bytes == Data("denied\n".utf8) { return false }
            }
            do {
                try await Task.sleep(for: Timing.permissionProbePoll)
            } catch {
                return nil
            }
        }
        if open.isRunning { open.terminate() }
        return nil
    }

    private static func screenRecording() async -> Bool? {
        guard let executable = Bundle.main.executableURL else { return nil }
        return await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = executable
            process.arguments = [argument, Permission.screenRecording.rawValue]
            process.standardOutput = FileHandle.nullDevice
            process.terminationHandler = { process in
                let status = process.terminationStatus
                let answer: Bool? = process.terminationReason == .exit && status <= 1 ? status == 0 : nil
                Log.setup.info(
                    "Fresh Screen Recording pid=\(process.processIdentifier) status=\(status)")
                continuation.resume(returning: answer)
            }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: nil)
                return
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Timing.permissionProbeSeconds) {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
    }
}
