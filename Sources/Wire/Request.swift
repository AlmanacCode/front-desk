// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// Every request a client can make. The wire is internal until a second client exists; 04's
/// command grammar is the public contract.
public enum Request: Sendable, Equatable {
    case hello(Hello)
    case doctor(DoctorRequest)
    case end(EndRequest)
    case run(RunRequest)
    case evaluate(EvaluateRequest)
    case forget(ForgetRequest)
    case setup(SetupRequest)
    /// Front Desk's Chrome extension, through the `computer` CLI that Chrome starts as its native
    /// messaging host.
    case browser(BrowserRequest)

    public var method: Method {
        switch self {
        case .hello: .hello
        case .doctor: .doctor
        case .end: .end
        case .run: .run
        case .evaluate: .evaluate
        case .forget: .forget
        case .setup: .setup
        case .browser: .browser
        }
    }

    public enum Method: String, Sendable, Codable {
        case hello
        case doctor
        case end
        case run
        case evaluate
        case forget
        case setup
        case browser
    }
}
