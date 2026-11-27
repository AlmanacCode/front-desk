// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// One line of a code-mode golden transcript: the CLI's request, a line of the exchange between the
/// host and the session's runner, or the host's reply. The transcripts are the contract between all
/// three, so both halves of the exchange are recorded, not only what the CLI sees.
public enum ScriptTranscriptLine: Sendable, Equatable, Codable {
    case cli(RequestEnvelope)
    case host(ToRunner)
    case runner(FromRunner)
    case reply(ReplyEnvelope<RunReply>)

    private enum CodingKeys: String, CodingKey {
        case cli, host, runner, reply
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let request = try container.decodeIfPresent(RequestEnvelope.self, forKey: .cli) {
            self = .cli(request)
        } else if let line = try container.decodeIfPresent(ToRunner.self, forKey: .host) {
            self = .host(line)
        } else if let line = try container.decodeIfPresent(FromRunner.self, forKey: .runner) {
            self = .runner(line)
        } else {
            self = .reply(try container.decode(ReplyEnvelope<RunReply>.self, forKey: .reply))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .cli(let request): try container.encode(request, forKey: .cli)
        case .host(let line): try container.encode(line, forKey: .host)
        case .runner(let line): try container.encode(line, forKey: .runner)
        case .reply(let reply): try container.encode(reply, forKey: .reply)
        }
    }
}
