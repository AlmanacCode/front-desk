# Code mode benchmark

Run on a free Mac with the current Front Desk build installed, setup completed,
and both agent CLIs signed in. This sends real input to Calculator and TextEdit.
The default Codex path comes from PATH, falling back to the T3 0.170.0 build. Override it with `--codex`.
`--native-config KEY=VALUE` can supply extra settings for the built-in arm if its
local computer-use tool requires them.

```sh
python3 scripts/bench/code-mode.py --live --out /tmp/front-desk-bench --repeats 3
```

The script runs all four arms serially. Use `--arm` and `--task` to narrow a run.
It configures the MCP arm for the subprocess, so the app's Codex toggle can stay
off. The MCP arm requests automatic review with `--approve-for-me` for that
noninteractive run. The Codex CLI arm needs access to Front Desk's socket and runs in a temporary
working directory with the full-access sandbox setting. The Claude CLI arm
enables Bash and approves the `computer` command.

Each run records wall time, all tool calls, calls that exercised the assigned
arm, token usage, observed result, and success in `results.jsonl`. It also saves
the raw event stream and stderr. Missing token usage is null. For repeatable
checks the harness seeds Calculator before each Calculator-based run. The note
tasks include saving a plain-text file through TextEdit, so the harness can
check exact contents outside the timer. Success requires independent verification
and at least one recorded call through the assigned arm. A built-in tool absent
from the T3 CLI's event stream cannot yield a passing built-in run.


## Warm transport on Calculator

Start Front Desk Dev with Accessibility enabled. Open a disposable Calculator
instance with one window showing zero, while another app stays in front. Close
any other Calculator instances or skip the run. Each trial presses Calculator
buttons. Run under an activation monitor when qualifying background behavior.

```sh
cli='/Applications/Front Desk Dev.app/Contents/Helpers/computer'
python3 scripts/bench/transport.py "$cli" --mode sequence --repetitions 5
python3 scripts/bench/transport.py "$cli" --mode cli --repetitions 20
python3 scripts/bench/transport.py "$cli" --mode batch --repetitions 20
python3 scripts/bench/transport.py "$cli" --mode js --repetitions 20
python3 scripts/bench/transport.py "$cli" --mode mcp --repetitions 20
```

The sequence mode reads Calculator, alternates 7 × 6 and 8 × 6 with five
button presses, and reads the result. It checks the display again outside the
timer. It leaves Calculator showing the last answer. Clear it before the
other modes, which warm the binding before sampling. It emits JSONL samples
and median/p90 in milliseconds. The batch arm reports two clicks as one
sample, then clears the fixture outside the sample. The direct MCP arm keeps
one stdio process open and measures the RPC without an agent. To see the host's
read, input and settle phases, launch Dev with `--for-agent -FrontDeskTiming YES`
and collect `log stream --level info --predicate 'category == "timing"'`.

See [the task matrix](CAPABILITIES.md) for live outcomes, failures and the next trials.

## Chrome background workflows

Start Front Desk Dev with no other browser profiles connected to that copy.
Run `uv run --with playwright playwright install chromium`, then
`uv run scripts/bench/browser.py`. This creates a disposable Chrome for Testing
profile with the checkout's extension and the installed Dev native bridge.
Playwright sets up the tabs, acts as the person during takeover, and checks the
result independently. Front Desk operates the background tab through its CLI.
The test uses a loopback site with an HttpOnly cookie and synthetic data.
It checks navigation, checkboxes, form edits, file contents, tab lifetime,
timeout and takeover. Printed times include the CLI round trip.

To run the optional live model trial, use a new private output directory and a signed-in Codex CLI.

```sh
uv run scripts/bench/browser.py --agent-out /tmp/front-desk-board-run
```

The direct run checks ink, scroll offsets, a hover menu and an HTML drop.
The model gets a fresh board and the tab ID with no coordinates. It can inspect
geometry and use the Front Desk MCP tool. The harness records events, wall time,
token usage and the observed outcome. Review the trace for shortcuts before
counting a pass. Keep traces out of version control. In a local run Codex took
40.409 seconds including automatic review, drew a stroke, clicked the revealed
receipt command and dropped the order into Dispatched in four MCP calls. The
fixture simulates printing and sends nothing to a printer.

Add `--public` to the browser command to run three network-dependent checks.
The disposable profile follows a reference link and goes back on Python's
documentation and Wikipedia. It creates and completes a local item on the
Playwright React TodoMVC demo, then checks its state after reloading. A site
redesign or network failure can break this run independently of the local tests.

## Real Preview trial

Quit Preview first and use a free Mac with thumbnails enabled. Run with the
same GUI lock as the other live scenarios. This runs a real signed-in Codex
agent, creates a new private directory and leaves the PDF open for inspection.

```sh
scripts/scenarios/lockf -t 10 /tmp/front-desk-gui.lock uv run scripts/bench/preview.py --agent-out /tmp/front-desk-pdf-run
```

Front Desk launches Preview first. The harness then opens the generated PDF
with macOS. Each new PDF has a randomly chosen three-digit carton count. The agent must use the fourth thumbnail, identify the count and
leave the PDF there. The harness re-reads the selected thumbnail and page
number independently and compares the PDF hash. Check the screenshot and
review the saved trace before accepting the trial. A copy of the text of
every page can appear in the accessibility tree even on the first page.

With the original fixed-count fixture, the first run took 38.485 seconds
and six calls. After exposing the relevant methods in the MCP tool description,
the second took 22.432 seconds and two calls. Each timing includes the model.
One run per version is too little to establish a speedup.

A separate cross-app trial starts from the same PDF and asks the model to
read the count, complete a shipping form, attach that file and save once.
Run it on a free Mac with Preview quit and the Dev browser setup above.

```sh
scripts/scenarios/lockf -t 10 /tmp/front-desk-gui.lock uv run scripts/bench/browser.py --dispatch-out /tmp/front-desk-dispatch-run
```

The form keeps a local draft with the SHA-256 digest computed in the browser.
The harness checks it against the original file, verifies the number of saves,
the untouched owner tab, carrier, quantity and selected PDF page. The page
does not send a shipment or transmit the file to a third party. The model
receives synthetic document contents and control labels. Keep the run output private.

## Local comparison on macOS 14.6, 2026-12-12

The Calculator test alternated 42 and 48. Each timed sequence included reading
the controls, clearing the display, pressing four more buttons and reading the
result. The native run used the interactive Codex computer-use session.
Front Desk used one CLI JavaScript call with a separate display check after
each trial. These are local tool timings without model generation. The native
and CLI transports differ, and five samples cannot establish general parity.

| Route | Warm trials in milliseconds | Median |
| --- | --- | --- |
| 0.2.0 | 3343, 3340, 3648, 3247, 3214 | 3340 |
| Native Codex | 1262, 1228, 1222, 1116, 1139 | 1222 |
| Dev with the new driver and adjacent reads | 1319, 1329, 1112, 1091, 1092 | 1112 |

One earlier Dev attempt stopped before input while a modifier was held. A fresh
read confirmed the unchanged display. The timing series started after release.
A separate Codex CLI run using the absolute Dev path completed in 17.45 seconds
with three tool calls including model time. The standalone Codex CLI lacked
the native computer-use tool, so there is no paired agent wall time.

Both routes navigated Slack to People and back. Both saved the same five
lines from TextEdit, including a Calculator value. Early Dev trials needed
recovery after a refused background shortcut and a user-input pause.
A later cold start completed without a handoff or foreground switch. After
a refused shortcut the script verified the newly created document was still
blank, closed it and used Command-N. It checked the save folder, UTF-8 encoding
and exact file bytes. This required a previously selected test folder.
Other cold attempts failed, so this is one completed case, not a success rate.

The final isolated Chrome test passed 12 consecutive runs. The five-step
redirect, fill, click, wait and read took 181 ms median on loopback. An earlier
trial lost the expected active tab. The subsequent runs recorded activation
events throughout the background portion of each test and saw no switch.
This is a controlled cookie-gated fixture. The native Codex browser host
was unavailable for a paired test.

### Follow-up with Chrome for Testing

Native Codex could operate the Chrome for Testing window through macOS
accessibility. On a separate cookie-gated loopback page, it followed the
invoice link, entered Trip, saved and read back the page in 1,518 ms across
two calls. It downloaded a 15-byte receipt and uploaded the same file through
the macOS picker. The page echoed the expected contents.

With the extension, Dev completed this workflow five times headless and
five times in a window. The same link, fill, save and read in a single CLI
transaction took 185 ms median headless and 166 ms median with a window.
These timings exclude startup, downloads and uploads. The owner tab remained
selected. Starting the headed browser through Playwright brought its app
forward for about three seconds. This compares one native accessibility run
with batched extension runs. It does not measure the Codex browser extension.

The regression test now types a draft on the original tab during a linked
invoice edit. It also opens two temporary profiles, names both Work using
the extension popup, verifies exact selection and ambiguous refusal, then
restarts one to check identity persistence. No real profile is needed.
Profile IDs come from extension storage. Use the ID printed by
`computer browsers` instead of a Chrome directory or a partial name.
Reinstalling the extension can reset the ID. Dev leaves registrations from a
release install in place, so the test registers Dev inside each temporary
profile's own browser data directory.

In the Codex 0.177.3 CLI, interactive approval was unavailable during
`exec`. Two attempted MCP calls were cancelled before reaching the app.
With automatic review for the run, the agent read Calculator, performed the
five clicks and verified 42 in 20.919 seconds across two MCP calls including
model and review time. Independent display verification passed.

## Concurrent browser and native document trials

Use the installed Dev build and the matching checkout. Install Playwright's Chromium
with `uv run --with playwright playwright install chromium`. The browser harness starts
Chrome for Testing headlessly in temporary profiles, registers the Dev bridge there
and loads the unpacked extension. Pass `--installed-chrome` to use the installed
Google Chrome binary instead. This loads the extension through Playwright’s private
pipe in a fresh headless profile. It leaves personal profiles alone. The harness
also selects an agent tab during a pending wait and verifies that selection alone
stops the next write until a fresh state read.

```sh
uv run scripts/bench/browser.py --installed-chrome --public
uv run scripts/bench/browser.py --public --samples 1000
uv run scripts/bench/browser.py --endurance 1800
uv run scripts/bench/browser.py --hard --concurrent-out /tmp/fd-team --download-only
uv run scripts/bench/preview.py --agent-out /tmp/fd-rotate --rotate
uv run scripts/bench/preview.py --agent-out /tmp/fd-reorder --reorder
FRONT_DESK_CLAUDE_MODEL=sonnet uv run scripts/bench/preview.py --agent-out /tmp/fd-pair --rotate --export --companion after
```

Use a new output directory for each model run. Keep traces private. The concurrent
and Preview runs use signed-in Codex by default and can consume model quota.
Set `FRONT_DESK_CLAUDE_MODEL=sonnet` to run these MCP tasks in Claude Code. This
disables built-in tools and limits the model to the Dev MCP JavaScript tool.
Only run one browser harness at a time with no other Dev profiles connected. Start Preview
trials with Preview quit on a free test Mac. Stage Manager can restrict drags.

Use `--companion before` or `--companion after` to open a second four-page
archive alongside the target. The arguments set the order of files handed to
Preview, which may choose either main window. The archive must stay open on
page one with its original bytes. The target and export are checked separately.
The trial moves a verified copy from Downloads into its output directory.

- `--endurance` uses three persistent scripted MCP clients in independent tabs.
  Each writes a distinct memo, toggles a checkbox and reads the title. Playwright
  types, scrolls and moves the pointer in the owner tab. Every round checks all
  fields and the activation event log. RSS includes Dev and its helpers, excludes
  Chrome, and can double count shared memory. CPU samples come from ps.
- `--concurrent-out` runs three independent agent sessions together on Excalidraw, TodoMVC
  and a local dispatch board. The diagram prompt includes gesture hints. Check
  scene bindings, group membership, downloaded image and persisted tasks separately
  from model claims. `--download-only` opens just the diagram tab with
  `--prefer-downloads`. Chrome's native picker APIs remain enabled in the
  profile. Omit the flag to test the editor's native save path. The main run
  checks that an ordinary tab, the owner tab and a reload retain native pickers.
- Add `--hard` to `--concurrent-out` for a 20-node diagram with a size constraint
  and a fourth agent editing a refund in a modal dialog. Verify the stored reason,
  receipt and attachment digest against the intended CSV and check the wrong buttons.
- `--samples` times warm title reads over one MCP connection. The crop test checks
  the actual ink pixels returned to the model. The main run also interrupts live
  batches with independent trusted click, key and wheel input.
- Preview checks PDF text and rotations from the saved file. A thumbnail selection
  alone cannot establish success. Add `--export` to save a uniquely named copy
  in Downloads. A matching PDF moves to the run folder after verification.

See [Claude trials](CLAUDE-TRIALS.md), [observed results](CAPABILITIES.md) and the [100-task catalog](TRIALS.md).

For physical memory, run `swift scripts/bench/footprint.swift` alongside the browser
test. Stop with Control-C or use `--once` for a snapshot. It samples macOS
`ri_phys_footprint` every five seconds, grouping Dev and its helpers separately
from the Chrome for Testing processes with a live Dev bridge. Use the same
`--installed-chrome` flag on the meter to sample Google Chrome processes with
a live Dev bridge instead. Close unrelated
Dev trials first. CPU is the change in user and system time for surviving PIDs
as a percent of one core. Compare measured and found counts for missing samples.
Within Dev, `scriptCount` and `scriptMiB` show the JavaScript workers already
included in the total. Sample both before and after a client exits. Named
conversations keep their variables for 30 idle minutes plus a maintenance
sweep. The disposable Claude MCP trials use a fresh session ID and reset
only their own variables when they finish, including on timeout.
No process names or arguments are logged. Browser GPU allocations are included
in Chrome. These figures measure the whole running setup, including idle workers.

To isolate the JS worker, run the following from the repository root.

```sh
swift build -c release --product Script
python3 scripts/bench/script-memory.py .build/release/Script
```

This sends 100,000 unique arithmetic snippets through one real worker socket.
Each reply must contain the value set by the first snippet. The test samples
physical memory every 10,000 calls. It excludes Chrome, the app and model time.

## PDF to manifest to browser

On a free test Mac with Preview and TextEdit quit and PDF thumbnails enabled:

```sh
uv run scripts/bench/browser.py --manifest-out /tmp/fd-manifest
```

The harness creates a four-page PDF and two existing same-named CSV files in
sibling folders under a Unicode path. It opens the PDF and the intended file.
An MCP session reads the reference and count, calculates a reserve, writes formulas and closes the manifest in
TextEdit, then uploads it to the local shipping form and saves a draft. The
verifier checks exact UTF-8 bytes, the other file, PDF hash, browser-computed
attachment hash, count, shipping choice and action counters. This exercises
editing in place. It does not exercise choosing a new Save As destination.

Standalone Preview and dispatch trials record native app activations separately for
setup and agent work, and sample the keyboard through `computer --json doctor`.
Exceptions include the keyboard state and time relative to the agent start.
A restored activation still fails. A person selecting a trial app can trigger
the same failure. Keyboard sampling can miss short interruptions. With existing
event-listening access, the monitor also records shared panel focus changes in
`sharedPanelEvents` without reading any key events. Check `panelMonitor` before
interpreting an empty list. These macOS notifications can also come from an
unrelated dialog. Compare their times with the trial actions and the keyboard
samples before attributing them. Check the artifact and both focus phases in
result.json. The PDF stays open
for inspection. Keep private model traces outside the repository.
