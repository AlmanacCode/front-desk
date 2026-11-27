// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Security

enum AppLocation {
    struct Copy: Equatable {
        let path: String
        let identifier: String
        let build: String
        let requirement: String?

        init?(_ url: URL) {
            let url = url.resolvingSymlinksInPath().standardizedFileURL
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                Self.isFamily(id)
            else { return nil }
            path = url.path
            identifier = id
            build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
            var code: SecStaticCode?
            var requirement: SecRequirement?
            var text: CFString?
            if SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
                let code, SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess,
                let requirement, SecRequirementCopyString(requirement, [], &text) == errSecSuccess
            {
                self.requirement = text as String?
            } else {
                self.requirement = nil
            }
        }

        static func isFamily(_ id: String) -> Bool {
            let family = "com.usealmanac.computeruse"
            return id == family || id.hasPrefix(family + ".")
        }

        var label: String { "\(path) (build \(build))" }
    }

    @MainActor
    static func otherCopies(running: URL = Bundle.main.bundleURL) -> [Copy] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let roots = [URL(filePath: "/Applications"), home.appending(path: "Applications")]
        var urls = roots.flatMap { root -> [URL] in
            do {
                return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            } catch {
                return []
            }
        }
        urls += NSWorkspace.shared.runningApplications.compactMap(\.bundleURL)
        for id in ["com.usealmanac.computeruse", "com.usealmanac.computeruse.dev", "com.usealmanac.computeruse.demo"] {
            urls += NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id)
        }
        urls += CommandLink().knownTargets.map {
            $0.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        }
        let actual = running.resolvingSymlinksInPath().standardizedFileURL.path
        return Set(urls.filter { $0.pathExtension == "app" }.map { $0.resolvingSymlinksInPath().standardizedFileURL })
            .compactMap(Copy.init)
            .filter { $0.path != actual }
            .sorted { $0.path < $1.path }
    }
}
