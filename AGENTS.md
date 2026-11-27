# Agents working on this repository

- Build and test: `scripts/fetch-engine` once, then `scripts/test`. Run `scripts/check` before
  every commit; CI runs both.
- Modules: `Wire` (protocol) ← `Core` (domain, no AppKit) ← `Engine` (the only module that names
  cua-driver) ← `Host` (the app). The `computer` CLI imports only `Wire`.
- Style: one primary type per file, 600 lines at most; comments say why; no Manager, Helper,
  Util or Service names; every duration lives in a `Timing.swift`.
- Escape hatches (`try?`, `Task {`, `Task.sleep`, `@unchecked Sendable`) are counted in
  `scripts/allowances.txt`; add a line with a reason or remove the hatch.
- Never put cua-driver's name, or the word "engine", in text a person or agent reads.
- Golden transcripts in `Tests/Transcripts` are the wire contract: change them only with the code
  that changes the contract, never to make a test pass.
- Run the app with `scripts/build-app --install` and `open -b`, never `swift run`.
