// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

extension Call {
    /// Page selection and serialization can outlast the caller. Recheck before publishing a file.
    public func checkPDFSave() async throws {
        guard await sessions.admits(session, agent: agent, at: clock.now()) else { throw SessionError.stopped }
        guard connected(), deadline.remaining > Timing.lineReserve else {
            throw Problem(.deadlineReached, detail: "The call ended before the PDF was saved. Inspect the destination.")
        }
        try mac.macState().checkScreen()
        try await sessions.check(DocumentTarget.viewer, for: session)
    }

    func processPDF(_ options: PDFOptions, _ run: inout Progress) async throws -> ScriptAnswer {
        guard let pdf else {
            throw Problem(
                .invalidCommand,
                detail: "Attach one saved PDF to this js call with pdf or computer js --pdf /absolute/file.pdf.")
        }
        try await sessions.check(DocumentTarget.viewer, for: session)
        await sessions.note(options.scan ? .screenshot : .read, app: "PDF", session: session)
        let (data, image) = try await pdf(options)
        if let image, let problem = appendImage(image, &run) {
            return .failed(problem: problem)
        }
        if options.export {
            run.script.actions.append(.init(line: "export pages", app: "PDF"))
            await sessions.note(.chose(action: "Export", label: "PDF pages"), app: "PDF", session: session)
        }
        return .done(value: .json(value: data, text: ""), printed: false)
    }
}
