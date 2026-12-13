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
