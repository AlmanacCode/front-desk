// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import CryptoKit
import Foundation
import Wire

/// One client on the socket. Reads requests line by line and answers each in order. The first
/// request must be `hello`; a line the host cannot read, or a protocol it does not speak, gets one
/// failed reply and ends this connection only.
struct ClientConnection: Sendable {
    let client: Descriptor
    let doctor: Doctor
    let sessions: Sessions
    let engine: any Engine
    let mac: MacAccess
    let instructions: AppInstructions
    let scripts: ScriptRunners
    /// Setup's side of every call: before setup, the first-contact card and the wait; after, the
    /// Fix card when a switch is off.
    let setup: SetupAccess
    /// Each session's screenshots and saved trees go in a folder of their own under this one.
    let caches: URL
    /// Agents named earlier from their signatures, for a command one of them started detached.
    let callers: VerifiedCallers
    /// Optional browser hub; nil only in isolated socket tests.
    var browser: BrowserDesk? = nil

    func serve() async {
        var lines = LineBuffer()
        var greeted = false
        var ending = false
        var agent: Agent?
        // After `shutdown` the stream still delivers what was in flight; drain it, then close, so
        // the descriptor is closed only once its reader thread is done with it.
        for await chunk in client.chunks(threadName: "host client \(client.rawValue)") where !ending {
            do {
                for line in try lines.append(chunk) where !ending {
                    ending = !(await answer(line, greeted: &greeted, agent: &agent))
                }
            } catch {
                send(ReplyEnvelope<NoResult>(id: nil, outcome: .failure(Self.unreadable)))
                ending = true
            }
            if ending { client.shutdown() }
        }
        client.close()
    }

    /// Answers one line. Returns false when the connection should end.
    private func answer(_ line: Data, greeted: inout Bool, agent: inout Agent?) async -> Bool {
        let started = ContinuousClock.now
        let envelope: RequestEnvelope
        do {
            envelope = try WireCoding.decode(RequestEnvelope.self, from: line)
        } catch {
            Log.socket.error("Unreadable request: \(error, privacy: .private)")
            send(ReplyEnvelope<NoResult>(id: nil, outcome: .failure(Self.unreadable)))
            return false
        }
        switch envelope.request {
        case .hello(let hello):
            guard hello.protocol == ProtocolVersion.current else {
                send(ReplyEnvelope<NoResult>(id: envelope.id, outcome: .failure(Self.versionMismatch)))
                return false
            }
            if let requested = hello.bundlePath, let running = doctor.bundle?.resolvingSymlinksInPath().path,
                requested != running
            {
                let action =
                    InstalledApp.isAllowed(URL(filePath: running))
                    ? "Quit the running copy and open \(requested) in Finder." : InstalledApp.moveInstruction
                send(
                    ReplyEnvelope<NoResult>(
                        id: envelope.id,
                        outcome: .failure(
                            Problem(
                                .permissionMissing,
                                detail: "This computer belongs to \(requested). The running copy is \(running). "
                                    + action))))
                return false
            }
            greeted = true
            let host = Software(name: Product.name, version: ProductVersion.current)
            send(ReplyEnvelope(id: envelope.id, outcome: .success(HelloReply(host: host))))
        case .doctor(let request):
            guard greeted else {
                send(ReplyEnvelope<NoResult>(id: envelope.id, outcome: .failure(Self.notGreeted)))
                return false
            }
            let report = await doctor.report(deadline: request.deadline, commandOnPath: request.commandOnPath)
            send(ReplyEnvelope(id: envelope.id, outcome: .success(report)))
        case .end(let request):
            guard greeted else {
                send(ReplyEnvelope<NoResult>(id: envelope.id, outcome: .failure(Self.notGreeted)))
                return false
            }
            let caller = await known(agent, claimed: request.session)
            agent = caller
            send(ReplyEnvelope(id: envelope.id, outcome: await end(request, agent: caller)))
        case .run(let request):
            guard greeted else {
                send(ReplyEnvelope<NoResult>(id: envelope.id, outcome: .failure(Self.notGreeted)))
                return false
            }
            let identifying = ContinuousClock.now
            let caller = await known(agent, claimed: request.session)
            let admitting = ContinuousClock.now
            agent = caller
            let session = caller.session(claimed: request.session)
            if let problem = await setup.admit(
                caller.name, session, Self.appNamed(request.lines), request.shell, request.deadline)
            {
                send(ReplyEnvelope(id: envelope.id, outcome: .success(RunReply(output: "", ran: [], problem: problem))))
                return true
            }
            let call = Call(
                session: session, agent: caller, request: request, engine: engine, sessions: sessions, mac: mac,
                instructions: instructions, files: SessionFiles(folder: folder(for: session)),
                connected: { [client] in !client.peerClosed() })
            if Log.timingEnabled {
                let decode = (identifying - started).timeInterval * 1_000_000
                let identity = (admitting - identifying).timeInterval * 1_000_000
                let admission = (ContinuousClock.now - admitting).timeInterval * 1_000_000
                Log.timing.info(
                    "socket run: decode \(Int(decode), privacy: .public) us; caller \(Int(identity), privacy: .public) us; admission \(Int(admission), privacy: .public) us"
                )
            }
            let reply = await call.run()
            // Only before sending: once the reply is out, the CLI reads it and closes at once.
            let delivered = !client.peerClosed() && send(ReplyEnvelope(id: envelope.id, outcome: .success(reply)))
            if !delivered, let command = Self.cutOff(request, reply) {
                Log.socket.notice("A call's answer did not reach its agent")
                await sessions.cutOff(session, command: command)
            }
        case .evaluate(let request):
            guard greeted else {
                send(ReplyEnvelope<NoResult>(id: envelope.id, outcome: .failure(Self.notGreeted)))
                return false
            }
            let identifying = ContinuousClock.now
            let caller = await known(agent, claimed: request.session)
            if Log.timingEnabled {
                let identity = (ContinuousClock.now - identifying).timeInterval * 1_000_000
                Log.timing.info("socket evaluate: caller \(Int(identity), privacy: .public) us")
            }
            agent = caller
            if let problem = await setup.admit(
                caller.name, caller.session(claimed: request.session), request.pdf == nil ? nil : "PDF", request.shell,
                request.deadline)
            {
                send(ReplyEnvelope(id: envelope.id, outcome: .success(RunReply(output: "", ran: [], problem: problem))))
                return true
            }
            var call = scriptCall(caller, session: request.session, shell: request.shell, deadline: request.deadline)
            if let path = request.pdf {
                let attachment = PDFAttachment(
                    path: path, files: call.files, output: request.pdfOutput, beforeSave: call.checkPDFSave)
                call.pdf = { try await attachment.process($0) }
            }
            let reply = await scripts.evaluate(request.code, call: call)
            let delivered = !client.peerClosed() && send(ReplyEnvelope(id: envelope.id, outcome: .success(reply)))
            if !delivered, !reply.ran.isEmpty || reply.problem?.effect == .unknown {
                Log.socket.notice("A js call's answer did not reach its agent")
                await sessions.cutOff(call.session, command: "computer js")
            }
        case .browser(let request):
            guard greeted else {
                send(ReplyEnvelope<NoResult>(id: envelope.id, outcome: .failure(Self.notGreeted)))
                return false
            }
            let claimed = request.session.map(SessionKey.init)
            let caller = await known(agent, claimed: claimed)
            agent = caller
            let session = caller.session(claimed: claimed)
            let reply: BrowserReply
            if let browser {
                reply = await browser.run(
                    request.action, session: session, agent: caller, deadline: request.deadline)
            } else {
                reply = BrowserReply(
                    output: "",
                    problem: Problem(.appNotFound, detail: "Browser control is unavailable in this host instance."))
            }
            _ = send(ReplyEnvelope(id: envelope.id, outcome: .success(reply)))
        case .setup:
            guard greeted else {
                send(ReplyEnvelope<NoResult>(id: envelope.id, outcome: .failure(Self.notGreeted)))
                return false
            }
            send(ReplyEnvelope(id: envelope.id, outcome: .success(SetupReply(output: await setup.open()))))
        case .forget(let request):
            guard greeted else {
                send(ReplyEnvelope<NoResult>(id: envelope.id, outcome: .failure(Self.notGreeted)))
                return false
            }
            let caller = await known(agent, claimed: request.session)
            agent = caller
            let call = scriptCall(
                caller, session: request.session, shell: .other, deadline: Deadline(fromNow: Timing.sessionRecord))
            send(ReplyEnvelope(id: envelope.id, outcome: await scripts.forget(call: call)))
        }
        return true
    }

    /// The app the first command names, for the first-contact card: "Claude Code wants to use Notes."
    static func appNamed(_ lines: [BatchLine]) -> String? {
        guard case .app(let name) = lines.first?.command else { return nil }
        return DocumentTarget(name) == nil ? name : DocumentTarget.viewer.name
    }

    /// How the next output names a call whose answer the agent never read, when it may have changed
    /// something: "click 12", or "a batch of 5 lines". Nil when nothing can have run.
    static func cutOff(_ request: RunRequest, _ reply: RunReply) -> String? {
        let ranAction = request.lines.prefix(reply.ran.count).contains { $0.command.acts }
        guard ranAction || reply.problem?.effect == .unknown else { return nil }
        return request.lines.count == 1 ? request.lines[0].text : "a batch of \(request.lines.count) lines"
    }

    private func end(_ request: EndRequest, agent: Agent) async -> Result<EndReply, Problem> {
        let session = agent.session(claimed: request.session)
        await browser?.release(session: session)
        do throws(SessionError) {
            let released = try await sessions.end(session, agent: agent, at: .now)
                .map(\.name)
            return .success(EndReply(released: released, output: Sessions.releaseText(released)))
        } catch {
            return .failure(error.problem)
        }
    }

    /// A call whose commands come from code, one at a time.
    private func scriptCall(
        _ caller: Agent, session claimed: SessionKey?, shell: AgentShell, deadline: Deadline
    ) -> Call {
        let session = caller.session(claimed: claimed)
        return Call(
            session: session, agent: caller, shell: shell, deadline: deadline, engine: engine, sessions: sessions,
            mac: mac, instructions: instructions, files: SessionFiles(folder: folder(for: session)),
            connected: { [client] in !client.peerClosed() })
    }

    /// A session's cache folder, named by a digest of its key so no conversation ID appears in a path.
    private func folder(for session: SessionKey) -> URL {
        let digest = SHA256.hash(data: Data(session.rawValue.utf8)).prefix(8).map { String(format: "%02x", $0) }
            .joined()
        return caches.appending(path: digest, directoryHint: .isDirectory)
    }

    /// Who is behind this connection, read once per connection: the CLI makes one call per run.
    private func known(_ agent: Agent?, claimed: SessionKey?) async -> Agent {
        if let agent { return agent }
        guard let caller = ProcessAncestry.caller(behind: client) else {
            // The kernel always names a connected peer; if it ever does not, calls still work and
            // Stop still binds to the session key.
            Log.socket.error("Could not identify a client's process")
            return Agent(name: "Unknown program", process: ProcessIdentity(pid: -1, startMicroseconds: 0))
        }
        return await Self.identify(caller.chain, responsible: caller.responsible, claimed: claimed, callers: callers)
    }

    /// The agent a caller is. A name comes only from a verified signature: in the caller's own
    /// ancestry, or, for a detached command whose ancestry was cut, the one verified earlier in
    /// the session it claims, from the same responsible app (`VerifiedCallers`), else its
    /// responsible app's own. The claimed session never names a caller by itself.
    static func identify(
        _ chain: [AgentIdentity.Ancestor], responsible: AgentIdentity.Ancestor?, claimed: SessionKey?,
        callers: VerifiedCallers
    ) async -> Agent {
        let named = AgentIdentity.resolve(chain, responsible: responsible)
        if let named, AgentIdentity.isVerified(chain) {
            if let claimed, let responsible {
                await callers.record(named, session: claimed, responsible: responsible.process)
            }
            return named
        }
        if AgentIdentity.isCut(chain), let claimed, let responsible,
            let earlier = await callers.agent(in: claimed, responsible: responsible.process)
        {
            Log.socket.info("A detached command is \(earlier.name, privacy: .public)'s, as earlier in its session")
            return earlier
        }
        return named ?? Agent(name: "Unknown program", process: ProcessIdentity(pid: -1, startMicroseconds: 0))
    }

    /// Returns false when the reply did not reach the client.
    @discardableResult
    private func send(_ reply: some Encodable) -> Bool {
        do {
            guard client.writeAll(try WireCoding.encodeLine(reply)) else {
                Log.socket.info("A client left before its reply")
                return false
            }
            return true
        } catch {
            Log.socket.fault("Cannot encode a reply: \(error, privacy: .public)")
            return false
        }
    }

    private static var unreadable: Problem {
        Problem(
            .internalError,
            detail: "\(Product.name) could not read the command, so nothing ran. "
                + "Make sure `computer` and \(Product.name) come from the same install.",
            category: .unavailable, context: ["reason": .string("request_unreadable")])
    }

    private static var notGreeted: Problem {
        Problem(
            .internalError,
            detail: "The command was sent before the connection was set up, so nothing ran. "
                + "Make sure `computer` and \(Product.name) come from the same install.",
            category: .unavailable, context: ["reason": .string("greeting_missing")])
    }

    private static var versionMismatch: Problem {
        Problem(
            .versionMismatch,
            detail: "\(Product.name) was just updated and needs to restart, so nothing ran. "
                + "Ask the user to quit and reopen \(Product.name), then run the command again.")
    }
}
