// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire

/// Installs the Chrome Native Messaging Host manifest for Front Desk's browser bridge across every
/// Chromium browser present on this Mac, so Chrome launches the bridge automatically per profile
/// without any command-line debugging flags.
enum BrowserManifests {
    private struct NativeManifest: Codable {
        let name: String
        let description: String
        let path: String
        let type: String
        let allowedOrigins: [String]

        private enum CodingKeys: String, CodingKey {
            case name, description, path, type
            case allowedOrigins = "allowed_origins"
        }
    }

    private struct TargetBrowser {
        let name: String
        let userDataRelativePath: String
    }

    private static let targets: [TargetBrowser] = [
        TargetBrowser(name: "Chrome", userDataRelativePath: "Library/Application Support/Google/Chrome"),
        TargetBrowser(name: "Chrome Beta", userDataRelativePath: "Library/Application Support/Google/Chrome Beta"),
        TargetBrowser(name: "Chrome Canary", userDataRelativePath: "Library/Application Support/Google/Chrome Canary"),
        TargetBrowser(name: "Brave", userDataRelativePath: "Library/Application Support/BraveSoftware/Brave-Browser"),
        TargetBrowser(name: "Edge", userDataRelativePath: "Library/Application Support/Microsoft Edge"),
        TargetBrowser(name: "Arc", userDataRelativePath: "Library/Application Support/Arc/User Data"),
        TargetBrowser(name: "Vivaldi", userDataRelativePath: "Library/Application Support/Vivaldi"),
        TargetBrowser(name: "Chromium", userDataRelativePath: "Library/Application Support/Chromium"),
    ]

    /// Writes the manifest into every installed Chromium browser's `NativeMessagingHosts` folder.
    /// Returns the names of browsers that were registered.
    @discardableResult
    static func register(
        bridgeExecutable: URL,
        development: Bool,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [String] {
        let bridgePath = bridgeExecutable.path(percentEncoded: false)
        guard FileManager.default.isExecutableFile(atPath: bridgePath) else {
            Log.ui.info(
                "Browser bridge binary not present at \(bridgePath, privacy: .public); skipping manifest install")
            return []
        }
        let manifest = NativeManifest(
            name: BrowserIdentity.nativeHostName,
            description: "Front Desk browser bridge",
            path: bridgePath,
            type: "stdio",
            allowedOrigins: [BrowserIdentity.allowedOrigin])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let payload: Data
        do {
            payload = try encoder.encode(manifest)
        } catch {
            Log.ui.error("Could not encode browser native manifest: \(error, privacy: .public)")
            return []
        }

        var installed: [String] = []
        let fm = FileManager.default
        for browser in targets {
            let userData = home.appending(path: browser.userDataRelativePath, directoryHint: .isDirectory)
            guard fm.fileExists(atPath: userData.path(percentEncoded: false)) else { continue }
            let hostsDir = userData.appending(path: "NativeMessagingHosts", directoryHint: .isDirectory)
            let fileURL = hostsDir.appending(path: "\(BrowserIdentity.nativeHostName).json")
            do {
                try fm.createDirectory(at: hostsDir, withIntermediateDirectories: true)
                let existing = fm.contents(atPath: fileURL.path(percentEncoded: false))
                if existing != payload {
                    // Both builds share a native host name. Starting Dev must never redirect
                    // an installed extension away from the release, even during a launch race.
                    if development && existing != nil { continue }
                    try payload.write(to: fileURL, options: development ? .withoutOverwriting : .atomic)
                }
                installed.append(browser.name)
            } catch {
                Log.ui.error(
                    "Could not write browser manifest for \(browser.name, privacy: .public): \(error, privacy: .public)"
                )
            }
        }
        return installed
    }

    /// Removes our Native Messaging Host manifests during "Remove Front Desk…", leaving any
    /// manifest that points to a different copy of the app untouched.
    static func unregister(
        bridgeExecutable: URL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [String] {
        let bridgePath = bridgeExecutable.path(percentEncoded: false)
        let fm = FileManager.default
        var left: [String] = []
        for browser in targets {
            let fileURL =
                home
                .appending(path: browser.userDataRelativePath, directoryHint: .isDirectory)
                .appending(path: "NativeMessagingHosts/\(BrowserIdentity.nativeHostName).json")
            let path = fileURL.path(percentEncoded: false)
            guard let data = fm.contents(atPath: path) else { continue }
            do {
                let manifest = try JSONDecoder().decode(NativeManifest.self, from: data)
                guard manifest.path == bridgePath else { continue }
                try fm.removeItem(at: fileURL)
            } catch {
                Log.ui.error("Could not remove browser manifest \(path, privacy: .public): \(error, privacy: .public)")
                left.append(path)
            }
        }
        return left
    }
}
