// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire

/// The file that lets Front Desk's Chrome extension reach Front Desk: Chrome's native messaging
/// host manifest, which names this app's `computer` as the program Chrome starts for the extension
/// and allows only the extension's origin. Written only where Chrome keeps its data, and recorded so
/// Remove takes it away.
struct ChromeHostManifest {
    let home: URL
    /// `<app>/Contents/Helpers/computer`.
    let command: String

    /// Chrome's per-user folder for these manifests.
    static let folder = "Library/Application Support/Google/Chrome/NativeMessagingHosts"
    static var relativePath: String { "\(folder)/\(ChromeExtension.hostName).json" }

    var file: URL { home.appending(path: Self.relativePath) }

    private struct Contents: Encodable {
        let name = ChromeExtension.hostName
        let description = "Front Desk"
        let path: String
        let type = "stdio"
        let allowedOrigins = [ChromeExtension.origin]

        enum CodingKeys: String, CodingKey {
            case name, description, path, type
            case allowedOrigins = "allowed_origins"
        }
    }

    /// The manifest's bytes.
    func contents() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(Contents(path: command))
    }

    /// Writes the manifest when Chrome has its data folder here, recording what it created. Returns
    /// the file, or nil when Chrome is not set up for this user.
    func install(written: inout Set<String>) -> URL? {
        let chrome = home.appending(path: "Library/Application Support/Google/Chrome", directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: chrome.path(percentEncoded: false)) else { return nil }
        // Recorded without a trailing slash, as Remove's list of what it may take away has it.
        let folder = home.appending(path: Self.folder)
        do {
            if !FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                written.insert(folder.path(percentEncoded: false))
            }
            let data = try contents()
            let current = FileManager.default.contents(atPath: file.path(percentEncoded: false))
            if current != data { try data.write(to: file, options: .atomic) }
            written.insert(file.path(percentEncoded: false))
            return file
        } catch {
            Log.setup.error("Could not let the Chrome extension reach Front Desk: \(error, privacy: .public)")
            return nil
        }
    }
}
