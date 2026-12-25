# Architecture

This page is a map. It says where things are and which rules hold everywhere; the code says how.
Read it before your first change.

## Bird's-eye view

An agent runs `computer app Notes` in its shell. The `computer` CLI parses the line into a typed
request and sends it over a unix socket to **Front Desk.app**, the host. The host decides
whether the agent may act (has the user pressed Stop? is the app one agents are kept out of? is
the user typing in it right now?), asks the engine to read or act, renders the result as state
text and sends it back. The CLI prints it and exits with a status that says what to do next.

```
agent's shell ─▶ computer ──── JSON-RPC 2.0, one JSON object per line, unix socket ────┐
                                                                                         ▼
Front Desk.app (host) ── Sessions (Core): Stop, kept-out apps, leases, yield, element IDs
  │                    ── menu bar, setup, live view, agent cursor, Settings (Host)
  ├─ Contents/MacOS/computer-use-engine   cua-driver, a child on stdio (Engine adapter)
  ├─ Contents/Helpers/computer-use-script one sandboxed JavaScript runner per code-mode session
  ├─ Contents/Helpers/computer            the CLI
  └─ Contents/Helpers/Practice.app        the practice app setup's "Watch it work" uses
```

macOS grants Accessibility and Screen Recording to an app, and charges a process's use of them to
the app that launched it. So the host is the only process that holds them, and everything that
needs them runs as its child. The CLI holds nothing and never touches an app.

**The engine is [cua-driver](https://github.com/trycua/cua)** (MIT, by Cua): the Rust and Swift
code that reads the accessibility tree, captures windows and posts input to background apps. We
build it in CI from the commit pinned in `vendor/cua-driver/pin.env`, with the patches in
`vendor/cua-driver/patches/`, each offered upstream:

| Patch | Why |
|---|---|
| 0001 element key | A stable key per element row, so IDs survive between reads and diffs are possible |
| 0002 telemetry feature | A build can leave the usage sender out; ours does |
| 0003 keystroke typing | `type` sends keys, so autocomplete and Return-to-send work |
| 0004 select text | `select` |
| 0005 event marker | Our input carries a marker, so the activity tap tells it from the user's |
| 0006 full-size event records | Focus records survive on macOS 14 |
| 0007 document-edit keys | Edit keys go only into the target element |
| 0008 Stage Manager frames | Windows in the Stage Manager strip capture and map correctly |
| 0009 host peers only | The engine serves only the host that started it, never another process |
| 0010 menu shortcut | A menu shortcut macOS keeps disabled in the background is reported, not dropped |
| 0011 click focuses | A click on an element without a press action focuses it |
| 0012 exact values | A value is reported exactly: a trailing line break stays, an empty field's placeholder is not its value |
| 0013 covered by sheet | An element an attached sheet covers is refused as covered, not as gone |
| 0014 host only | The engine starts only as the app's own child: run any other way, macOS would lend it the app's switches |
| 0018 background menus and launches | A menu runs in the background for any of the app's windows (focus record, no raise) and for items macOS validates only in an active app (AppKit activation posted to that app alone); its launch guard is no longer reached: the host opens apps itself |
| 0068 session display name | The engine refuses an ended session's name for good, so the host sends `<name tag>#<id>`; the cursor draws only the name and takes its colour from it |

People and agents never see the engine's name: it is renamed in the bundle, and `scripts/check`
keeps it out of UI text, CLI output, Problems and the skill. This page, the README and the notices
name it, because developers deserve to know what they run.

## Code map

`Package.swift` is the only build description. Modules, in import order:

**`Sources/Wire`**: the protocol both sides compile. JSON-RPC envelopes, typed requests and
replies (`Run`, `Evaluate`, `Hello`, `Doctor`, `Setup`), `Problem` and `ProblemType`, `Command`
(one parsed CLI line), key names, `HostPaths` (every file the host uses, by bundle ID), protocol
and product versions. Foundation only.

**`Sources/Core`**: every decision, in plain Swift with no AppKit. `Sessions` (an actor) is the
one authority on who is working: it admits or refuses each call, holds window leases, applies Stop,
the yield rule and the kept-out apps, and emits `SessionEvent`s for the UI. `Call` is one
agent-visible call (a command, a batch or a `js` run). `StateText`, `ElementText` and `Revision`
render windows and diffs; `ElementIDs` keeps IDs from repeating. `ProtectedApps` has three tiers.
`Engine` is the protocol the host calls; `Timing` and `Limits` hold every duration and cap.

**`Sources/Engine`**: the adapter, and the only module that knows cua-driver exists.
`CuaDriverEngine` spawns and supervises the child (`EngineProcess`, `posix_spawn` with
close-on-exec), speaks multiplexed MCP over stdio (`MCPMessage`), gives each request a deadline, and restarts a
crashed child with backoff. An expired mutation keeps its destination reserved until the native call answers. Different
windows can accept independent input and reads. Keyboard and menu commands share an app turn. The adapter maps records and refusals to Core types
(`ElementRecords`, `EngineRefusals`).

**`Sources/Host`**: the app, by feature folder. `App/` (lifetime, single instance, updates),
`Socket/` (listener, peer uid check, caller identity from code signatures), `Activity/` (the
listen-only tap that notices the user, secure input, lock state, the display kept on while
agents work), `Stop/` (⌃⌘⎋), `Reading/` and
`Control/` (the Mac side of reading and acting, the screen hold, kept-out choices in the
keychain, opening apps behind the person's app, putting the person's app back in front), `Script/` (one runner per code-mode session, with its limits), `Setup/`,
`AgentConnections/` (skills and the `computer` link, every write recorded), `Menu/` (`HostModel`,
the one projection of session events the UI reads), `LiveView/`, `Settings/` (incl. Remove),
`Permissions/`, `Report/`.

**`Sources/computer`**: the CLI. A hand-written parser (`CommandParser`) and help (`HelpText`),
a socket client that starts the host if needed, text and JSON output.

**`Sources/Script`**: code mode's runner. One JavaScriptCore context per session; the `computer`
object; a rewrite of top-level declarations on [acorn](https://github.com/acornjs/acorn) so
variables survive between calls. App Sandbox, no other entitlement, no files, network, processes or
timers; it reaches the Mac only through the host, on an inherited socket.

**`Sources/Practice`**: a tiny app with its own bundle ID, so setup's practice run never needs an
exception to "agents are kept out of Front Desk".

**`Tests/`**: one target per module, swift-testing. `Tests/Transcripts` holds golden JSONL
exchanges: the wire contract. `Tests/EngineTests/Replies` holds recorded engine replies and
`Goldens` the state text rendered from them.

**`scripts/`**: `build-app` (lay out, sign inside out), `check-signatures` (what ships),
`fetch-engine`, `engine-id`, `check` (the repository's rules), `test`, `release`,
`generate-appcast`, `publish-check`.
**`resources/`**: Info.plist templates, entitlements, the skill, per-app instructions.
**`vendor/`**: the engine pin, patches and checksums; acorn.

## Invariants

- **The CLI imports only `Wire`.** It cannot hold state, reach the engine or do anything that needs
  a switch. CI builds with `--explicit-target-dependency-import-check error`.
- **`Sessions` is the only authority on sessions.** The UI never keeps its own idea of who is
  working; `HostModel` is written only from session events.
- **Every action passes `Sessions` first.** CLI lines, batches and code mode all go through the
  same Stop, kept-out, lease, yield and deadline checks. Nothing calls the engine around it.
- **Only `Engine` names cua-driver; only `Script` links JavaScriptCore.** No `@MainActor` in
  `Core` or `Wire`.
- **One identity.** Host, CLI, engine, runner and practice app ship in one signed `.app`, one cask
  and one update. The bundle ID and Team ID never change, so switches survive updates.
- **Front Desk never brings an app forward.** Input goes to apps where they are, and anything only
  the front app takes ends with `needs_front`. Only the host opens apps (`Control/AppOpening`):
  activation off and never hidden, which macOS keeps behind the person's app unless the app
  insists. An app that insists (it is built on Chromium, or the host saw it come forward after
  opening it) is not opened; the person opens it. The engine may not launch apps at all. An app
  that still comes forward because of an agent (its input, an app Front Desk opened, an app started
  just after an agent's input) is put back at once by `Control/FrontKeeper`, through the keyboard
  keeper's give-back, unless the person clicked or pressed a key just before.
- **The engine serves only the host.** It runs as the host's child over stdio, patch 0009 makes
  its socket refuse every other process, and patch 0014 makes the binary refuse to start unless the
  app started it (macOS charges a copy in `Contents/MacOS` that runs on its own to the app, switches
  and all), so nothing can skip the host's checks.
- **Remove undoes every write.** Setup records each file and link it writes
  (`AgentConnections/WrittenFiles`); Remove reads that record.
- **Problem types, exit statuses, the CLI grammar and the state text are public API**
  ([docs/public-api.md](docs/public-api.md)); the wire protocol is internal.

## Cross-cutting concerns

**Errors.** One shape: an RFC 9457 `Problem` with a stable `type`, a plain `detail` with one next
step, a `category` and an `effect` (did anything run?). Code reads `type`, never `detail`. The
engine's errors are classified once, in `Engine`. An action whose outcome is unknown (the engine
died mid-call) is never repeated by the host; it answers `outcome_unknown`.

**Concurrency.** Swift 6 language mode, complete strict checking, warnings as errors in CI.
Actors own mutable state (`Sessions`, `CuaDriverEngine`); the UI is `@MainActor`. Each escape hatch
(`try?`, `Task {`, `Task.sleep`, `@unchecked Sendable`, locks) is listed with its reason in
`scripts/allowances.txt`, and `scripts/check` fails when the code and the list disagree.

**Time.** Every duration lives in a `Timing.swift`; every cap in `Limits`.

**Logging.** `os.Logger`, one category per area. App text is always `.private`.

**Updates.** Sparkle 2, EdDSA-signed, checked daily, installed only while no agent holds an app
(`App/Updates.swift`). Development builds have no appcast.

**Carried copies.** Another app may carry this one in its `Contents/Helpers`, built with
`scripts/build-app --almanac`. `InstalledApp.carrier` judges the location by the outer app,
`Product.name` reads the bundle's own name, and without an appcast the outer app's updater replaces
both. Onboarding is the outer app's too: `Setup.isCarried` keeps the setup window, its cards and the
agents' files away, and a call without Accessibility answers `permission_missing`. After an update
the host sees a new file where it was started from (`App/LaunchedExecutable.swift`) and restarts
once no agent holds an app.

## Glossary

| Word | Means |
|---|---|
| host | Front Desk.app's own process |
| engine | cua-driver, the child that reads apps and sends input |
| agent / agent app | the AI program / the app it runs in (T3 Code, Codex, Claude) |
| user | the person at the Mac |
| session | one agent conversation's use of the Mac, keyed by its thread ID |
| engine session | what the engine calls a session: one stretch of work, from a session's first read until its last app is released. Each has an ID of its own, never used again |
| name tag | the name a session's cursor, tile and Recently rows show ("Claude 1"). Only a label: the same name is worn again later |
| call | one agent-visible request: a command, a batch, or a `js` run |
| lease | one session's hold on a window (or on the app menu when no window is open); another session gets `window_in_use` for a conflicting action |
| Stop | the user ends an agent's work (⌃⌘⎋, the menu, the live view) |
| yield | the agent waits while the user uses its app |
| kept-out apps | `ProtectedApps`: built in, on by default, or chosen by the user |
| state text | what an agent reads about a window: a tree or a diff, then the focus |
| element ID | the number that starts an element line; never repeats in a conversation |
| code mode | `computer js`, JavaScript on the same commands |
| skill | the Markdown file setup puts where each agent looks for skills |
