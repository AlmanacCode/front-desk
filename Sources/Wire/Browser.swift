// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// Shared constants for Front Desk's zero-flag browser extension and Native Messaging bridge.
public enum BrowserIdentity {
    /// Deterministic Chrome extension ID derived from `Extension/manifest.json`'s public key.
    public static let extensionID = "dadmagddcclbbjhjbcammehlanbobndl"

    /// Native Messaging host name registered with Chromium browsers.
    public static let nativeHostName = "com.usealmanac.frontdesk.browser"

    /// Allowed origin written into each browser's NativeMessagingHosts manifest.
    public static let allowedOrigin = "chrome-extension://\(extensionID)/"

    /// Name of the helper executable bundled inside `Contents/Helpers/`.
    public static let bridgeExecutableName = "front-desk-browser-bridge"
}

extension BrowserAction {
    /// A malformed explicit target must never become an implicit action on the current tab.
    public static func tabID(from value: JSONValue) -> Int? {
        let id: Int?
        switch value {
        case .number(let n): id = Int(exactly: n)
        case .string(let s): id = Int(s)
        default: return nil
        }
        guard let id, id > 0, id <= Int32.max else { return nil }
        return id
    }
}

/// Summary of one connected Chromium browser profile.
public struct BrowserProfileInfo: Sendable, Equatable, Codable {
    public let id: String
    public let browser: String
    public let profile: String
    public let fileAccessAllowed: Bool
    public let verifiedUploads: Bool
    public let tabCount: Int
    public let attachedCount: Int

    public init(
        id: String,
        browser: String,
        profile: String,
        fileAccessAllowed: Bool,
        verifiedUploads: Bool,
        tabCount: Int,
        attachedCount: Int
    ) {
        self.id = id
        self.browser = browser
        self.profile = profile
        self.fileAccessAllowed = fileAccessAllowed
        self.verifiedUploads = verifiedUploads
        self.tabCount = tabCount
        self.attachedCount = attachedCount
    }
}

/// Summary of one open browser tab.
public struct BrowserTabInfo: Sendable, Equatable, Codable {
    public let profileID: String
    public let browser: String
    public let profile: String
    public let tabID: Int
    public let windowID: Int
    public let title: String
    public let url: String
    public let active: Bool
    public let pinned: Bool
    public let attached: Bool

    public init(
        profileID: String,
        browser: String,
        profile: String,
        tabID: Int,
        windowID: Int,
        title: String,
        url: String,
        active: Bool,
        pinned: Bool,
        attached: Bool
    ) {
        self.profileID = profileID
        self.browser = browser
        self.profile = profile
        self.tabID = tabID
        self.windowID = windowID
        self.title = title
        self.url = url
        self.active = active
        self.pinned = pinned
        self.attached = attached
    }
}

/// One browser operation sent from the CLI (or code mode) to `Front Desk.app`.
public enum BrowserAction: Sendable, Equatable, Codable {
    case listBrowsers
    case resolveBrowser(profile: String?)
    case listTabs(profile: String?)
    case openTab(url: String, profile: String?, foreground: Bool, preferDownloads: Bool? = nil)
    case selectTab(tabID: Int, profile: String?)
    case state(tabID: Int?, full: Bool, screenshot: Bool)
    case find(tabID: Int?, words: String)
    case screenshot(tabID: Int?, file: String?, region: [Int]? = nil)
    case click(tabID: Int?, target: Target, options: Click)
    case set(tabID: Int?, id: ElementID, text: String)
    case type(tabID: Int?, text: String)
    case paste(tabID: Int?, text: String)
    case key(tabID: Int?, chords: [KeyChord])
    case scroll(tabID: Int?, target: Target, direction: ScrollDirection, pages: Int)
    case drag(tabID: Int?, from: ScreenshotPoint, to: ScreenshotPoint)
    case upload(tabID: Int?, target: Target, files: [String])
    case goto(tabID: Int?, url: String)
    case back(tabID: Int?)
    case forward(tabID: Int?)
    case reload(tabID: Int?)
    case eval(tabID: Int?, expression: String)
    case readSelection(tabID: Int?)
    case webmcpList(tabID: Int?)
    case webmcpCall(tabID: Int?, tool: String, inputJSON: String)
    case focus(tabID: Int?)
    case close(tabID: Int?)
    case detach(tabID: Int?)
    case transaction(
        tabID: Int?, profile: String?, url: String?, foreground: Bool, closeAfter: Bool, stepsJSON: String)
    case parallel(profile: String?, tasksJSON: String)
    case read(tabID: Int?, what: String, selector: String?)
    case ocr(tabID: Int?, query: String?)
    case clickText(tabID: Int?, text: String)
    case network(tabID: Int?, download: String? = nil)
    case fetch(tabID: Int?, url: String, method: String, body: String?, headersJSON: String?)
    case skill(op: String, name: String?, payloadJSON: String?)
    case jev(op: String, payloadJSON: String)

    /// Whether the action can change a browser tab, page, or saved state.
    public var acts: Bool {
        switch self {
        case .listBrowsers, .resolveBrowser, .listTabs, .state, .find, .screenshot, .readSelection, .webmcpList, .read,
            .ocr, .network:
            return false
        case .skill(let op, _, _):
            return op.lowercased() != "list"
        case .jev(let op, _):
            let lower = op.lowercased()
            return lower == "enable" || lower == "disable"
        default:
            return true
        }
    }
}

/// Wire request for a browser command, sharing the same session key and deadline as native calls.
public struct BrowserRequest: Sendable, Equatable, Codable {
    public let session: String?
    public let shell: AgentShell?
    public let deadline: Deadline
    public let action: BrowserAction

    public init(session: String? = nil, shell: AgentShell? = nil, deadline: Deadline, action: BrowserAction) {
        self.session = session
        self.shell = shell
        self.deadline = deadline
        self.action = action
    }
}

/// Wire reply for a browser command: plain text for the CLI/agent plus optional structured payload.
public struct BrowserReply: Sendable, Equatable, Codable {
    public let output: String
    public let problem: Problem?
    public let data: JSONValue?
    /// Host-only. The CLI receives the file path. Code mode adds the image to RunReply.
    public var image: ScriptImage?
    private enum CodingKeys: String, CodingKey { case output, problem, data }

    public init(output: String, problem: Problem? = nil, data: JSONValue? = nil) {
        self.output = output
        self.problem = problem
        self.data = data
    }
}

/// Envelope exchanged as line-delimited JSON between `front-desk-browser-bridge` and `Front Desk.app`.
public struct BrowserBridgePacket: Sendable, Equatable, Codable {
    public let id: Int?
    public let method: String?
    public let params: JSONValue?
    public let result: JSONValue?
    public let error: String?
    public let event: String?
    public let browser: String?
    public let profile: String?
    public let payload: JSONValue?

    public init(
        id: Int? = nil,
        method: String? = nil,
        params: JSONValue? = nil,
        result: JSONValue? = nil,
        error: String? = nil,
        event: String? = nil,
        browser: String? = nil,
        profile: String? = nil,
        payload: JSONValue? = nil
    ) {
        self.id = id
        self.method = method
        self.params = params
        self.result = result
        self.error = error
        self.event = event
        self.browser = browser
        self.profile = profile
        self.payload = payload
    }
}
