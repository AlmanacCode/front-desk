// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// The apps agents never operate, read or not. Three tiers:
///
/// - `builtIn`: Front Desk itself, terminals, code editors and agent apps, and the macOS
///   processes that ask for passwords and consent. An agent in any of these could approve its own
///   actions or read what it should not, so the user cannot remove them.
/// - `byDefault`: password managers, Keychain Access, iPhone Mirroring and System Settings. Out
///   from the start; the user may let agents in, one listing at a time.
/// - `chosen`: apps the user added.
///
/// They promise one thing, that agents never operate these apps. They do not protect against an
/// agent being tricked by what it reads: an agent has a shell, which no app list reaches.
public struct ProtectedApps: Sendable, Equatable {
    public let ownBundleIDs: Set<String>
    public private(set) var choices: Choices

    public init(ownBundleIDs: Set<String>, choices: Choices = Choices()) {
        self.ownBundleIDs = ownBundleIDs
        self.choices = choices
    }

    public enum Tier: String, Sendable, Codable {
        case builtIn
        case byDefault
        case chosen
    }

    /// One listing: an app, or a family of apps that share a bundle ID prefix (`com.openai.codex*`
    /// covers its beta and nightly builds).
    public struct Listing: Sendable, Equatable, Identifiable {
        /// Stable across releases: the user's choices name entries by it.
        public let id: String
        /// What the user and the agent read: "1Password", "Terminal".
        public let name: String
        public let bundleIDs: [String]
        public let tier: Tier

        public init(id: String, name: String, bundleIDs: [String], tier: Tier) {
            self.id = id
            self.name = name
            self.bundleIDs = bundleIDs
            self.tier = tier
        }

        func matches(_ bundleID: String) -> Bool {
            bundleIDs.contains { pattern in
                let pattern = pattern.lowercased()
                let id = bundleID.lowercased()
                return pattern.hasSuffix("*") ? id.hasPrefix(pattern.dropLast()) : id == pattern
            }
        }
    }

    /// What the user changed: default entries they let agents into, and apps they added.
    public struct Choices: Sendable, Equatable, Codable {
        public var allowed: Set<String>
        public var added: [ChosenApp]

        public init(allowed: Set<String> = [], added: [ChosenApp] = []) {
            self.allowed = allowed
            self.added = added
        }
    }

    public struct ChosenApp: Sendable, Equatable, Codable {
        public let bundleID: String
        public let name: String

        public init(bundleID: String, name: String) {
            self.bundleID = bundleID
            self.name = name
        }
    }

    /// The listing that keeps agents out of the app with this bundle ID, if any.
    public func listing(for bundleID: String) -> Listing? {
        if ownBundleIDs.contains(where: { $0.lowercased() == bundleID.lowercased() }) {
            return Listing(id: "computer-use", name: "Front Desk", bundleIDs: [bundleID], tier: .builtIn)
        }
        if let listing = Self.builtIn.first(where: { $0.matches(bundleID) }) { return listing }
        if let listing = Self.byDefault.first(where: { $0.matches(bundleID) }), !choices.allowed.contains(listing.id) {
            return listing
        }
        return choices.added.first { $0.bundleID.lowercased() == bundleID.lowercased() }.map {
            Listing(id: $0.bundleID, name: $0.name, bundleIDs: [$0.bundleID], tier: .chosen)
        }
    }

    /// Whether agents may use the app; an app with no bundle ID (a bare process) is judged by
    /// nothing here.
    public func check(_ app: App) throws(SessionError) {
        guard let bundleID = app.bundleID, listing(for: bundleID) != nil else { return }
        throw .appProtected(app: app.name.isEmpty ? listing(for: bundleID)?.name ?? bundleID : app.name)
    }

    public func isProtected(_ app: App) -> Bool {
        app.bundleID.map { listing(for: $0) != nil } ?? false
    }

    public mutating func allow(_ listingID: String) {
        guard Self.byDefault.contains(where: { $0.id == listingID }) else { return }
        choices.allowed.insert(listingID)
    }

    public mutating func keepOut(_ listingID: String) {
        choices.allowed.remove(listingID)
    }

    /// Adds an app the user picked. An app already kept out by a tier above needs no listing.
    public mutating func add(_ app: ChosenApp) {
        guard listing(for: app.bundleID) == nil else { return }
        choices.added.append(app)
    }

    public mutating func remove(chosen bundleID: String) {
        choices.added.removeAll { $0.bundleID == bundleID }
    }

    /// Kept out always. Bundle IDs as each app ships them; a test checks every listing.
    public static let builtIn: [Listing] = [
        Listing(id: "terminal", name: "Terminal", bundleIDs: ["com.apple.Terminal"], tier: .builtIn),
        Listing(id: "iterm2", name: "iTerm2", bundleIDs: ["com.googlecode.iterm2"], tier: .builtIn),
        Listing(id: "ghostty", name: "Ghostty", bundleIDs: ["com.mitchellh.ghostty"], tier: .builtIn),
        Listing(id: "warp", name: "Warp", bundleIDs: ["dev.warp.Warp*"], tier: .builtIn),
        Listing(id: "alacritty", name: "Alacritty", bundleIDs: ["org.alacritty"], tier: .builtIn),
        Listing(id: "kitty", name: "kitty", bundleIDs: ["net.kovidgoyal.kitty"], tier: .builtIn),
        Listing(id: "hyper-terminal", name: "Hyper", bundleIDs: ["co.zeit.hyper"], tier: .builtIn),
        Listing(id: "wezterm", name: "WezTerm", bundleIDs: ["com.github.wez.wezterm"], tier: .builtIn),
        Listing(id: "tabby", name: "Tabby", bundleIDs: ["org.tabby"], tier: .builtIn),
        Listing(id: "rio", name: "Rio", bundleIDs: ["com.raphaelamorim.rio"], tier: .builtIn),
        Listing(id: "wave", name: "Wave", bundleIDs: ["dev.commandline.waveterm"], tier: .builtIn),
        Listing(id: "cmux", name: "cmux", bundleIDs: ["com.cmuxterm.app"], tier: .builtIn),
        Listing(id: "t3code", name: "T3 Code", bundleIDs: ["com.t3tools.t3code*"], tier: .builtIn),
        Listing(id: "cursor", name: "Cursor", bundleIDs: ["com.todesktop.230313mzl4w4u92"], tier: .builtIn),
        Listing(id: "vscode", name: "Visual Studio Code", bundleIDs: ["com.microsoft.VSCode*"], tier: .builtIn),
        Listing(id: "windsurf", name: "Windsurf", bundleIDs: ["com.exafunction.windsurf*"], tier: .builtIn),
        Listing(id: "zed", name: "Zed", bundleIDs: ["dev.zed.Zed*"], tier: .builtIn),
        Listing(id: "claude", name: "Claude", bundleIDs: ["com.anthropic.claudefordesktop*"], tier: .builtIn),
        Listing(id: "chatgpt", name: "ChatGPT", bundleIDs: ["com.openai.chat*", "com.openai.codex*"], tier: .builtIn),
        Listing(id: "antigravity", name: "Antigravity", bundleIDs: ["com.google.antigravity*"], tier: .builtIn),
        Listing(
            id: "almanac", name: "Almanac", bundleIDs: ["com.usealmanac.desktop*", "org.openalmanac.gui"],
            tier: .builtIn),
        Listing(
            id: "security-agent", name: "macOS security prompts", bundleIDs: ["com.apple.SecurityAgent"], tier: .builtIn
        ),
        Listing(
            id: "notification-center", name: "macOS security prompts", bundleIDs: ["com.apple.UserNotificationCenter"],
            tier: .builtIn),
        Listing(
            id: "local-authentication", name: "macOS security prompts",
            bundleIDs: ["com.apple.LocalAuthenticationRemoteService", "com.apple.LocalAuthentication.UIAgent"],
            tier: .builtIn),
        Listing(id: "loginwindow", name: "the login window", bundleIDs: ["com.apple.loginwindow"], tier: .builtIn),
    ]

    /// Kept out until the user lets agents in.
    public static let byDefault: [Listing] = [
        Listing(id: "passwords", name: "Passwords", bundleIDs: ["com.apple.Passwords*"], tier: .byDefault),
        Listing(
            id: "keychain-access", name: "Keychain Access", bundleIDs: ["com.apple.keychainaccess"], tier: .byDefault),
        Listing(
            id: "1password", name: "1Password", bundleIDs: ["com.1password.*", "com.agilebits.onepassword*"],
            tier: .byDefault),
        Listing(id: "bitwarden", name: "Bitwarden", bundleIDs: ["com.bitwarden.desktop"], tier: .byDefault),
        Listing(id: "dashlane", name: "Dashlane", bundleIDs: ["com.dashlane.*"], tier: .byDefault),
        Listing(id: "lastpass", name: "LastPass", bundleIDs: ["com.lastpass.*"], tier: .byDefault),
        Listing(id: "nordpass", name: "NordPass", bundleIDs: ["com.nordsec.nordpass*"], tier: .byDefault),
        Listing(id: "proton-pass", name: "Proton Pass", bundleIDs: ["me.proton.pass*"], tier: .byDefault),
        Listing(
            id: "iphone-mirroring", name: "iPhone Mirroring", bundleIDs: ["com.apple.ScreenContinuity"],
            tier: .byDefault),
        Listing(
            id: "system-settings", name: "System Settings", bundleIDs: ["com.apple.systempreferences"],
            tier: .byDefault),
    ]
}
