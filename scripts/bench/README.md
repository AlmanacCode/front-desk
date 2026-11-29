# Code mode benchmark

Run on a free Mac with the current Front Desk build installed, setup completed,
and both agent CLIs signed in. This sends real input to Calculator and TextEdit.
The default Codex path is the T3 0.170.0 build. Override it with `--codex`.
`--native-config KEY=VALUE` can supply extra settings for the built-in arm if its
local computer-use tool requires them.

```sh
python3 scripts/bench/code-mode.py --live --out /tmp/front-desk-bench --repeats 3
```

The script runs all four arms serially. Use `--arm` and `--task` to narrow a run.
It configures the MCP arm for the subprocess, so the app's Codex toggle can stay
off. The Codex CLI arm needs access to Front Desk's socket and runs in a temporary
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

## Message latency

Run `python3 scripts/bench/message-latency.py /path/to/computer` with each build
on the same Mac. This times a padded MCP ping over a pipe, from writing the
request through reading the reply. Each size gets one warm-up and nine measured
round trips. It exercises framing and JSON decoding without opening an app.


## Background click latency

Run the following on a Mac with Front Desk installed and its permissions enabled.

```sh
scripts/bench/click-latency --live "$(command -v computer)" > /tmp/front-desk-clicks.json
```

Add `--large` before `--live` to exercise a window with 1,400 additional controls
and an initially empty text field. Use `--rows N` for a specific number of additional
controls. After the row option, use `--layout grouped` to place the controls inside a
named accessibility group, or `--layout sibling` to put them in Beta. The default
places the controls directly in Alpha’s accessibility tree. The benchmark fails if the fixture reports becoming active at any point.

The benchmark creates two disposable background windows and clicks a button in
Alpha through one MCP connection. It alternates element IDs and screenshot
coordinates in balanced groups of four. The JSON includes four warm-up clicks,
12 measured clicks per path, and the median for each path.

`effect_ms` ends when the button handler runs. `confirmation_ms` measures the
remaining time until the caller has read and decoded the reply. `total_ms`
covers both. Each trial checks the receiving window, press count, visible label
in the reply, and that the receiving app was in the background at delivery.

## Warm transport on Calculator

Start Front Desk Dev with Accessibility enabled. Open a disposable Calculator
instance with one window showing zero, while another app stays in front. Close
any other Calculator instances or skip the run. Each trial presses Calculator
buttons. Run under an activation monitor when qualifying background behavior.

```sh
cli='/Applications/Front Desk Dev.app/Contents/Helpers/computer'
python3 scripts/bench/transport.py "$cli" --mode cli --repetitions 20
python3 scripts/bench/transport.py "$cli" --mode batch --repetitions 20
python3 scripts/bench/transport.py "$cli" --mode js --repetitions 20
python3 scripts/bench/transport.py "$cli" --mode mcp --repetitions 20
```

The benchmark warms the app binding before sampling. It emits JSONL samples
and median/p90 in milliseconds. The batch arm reports two clicks as one
sample, then clears the fixture outside the sample. The direct MCP arm keeps
one stdio process open and measures the RPC without an agent. To see the host's
read, input and settle phases, launch Dev with `--for-agent -FrontDeskTiming YES`
and collect `log stream --level info --predicate 'category == "timing"'`.
For a single-click script, `call js.click` measures the action and
`call js.reply` measures preparation of the final reply, including any window
read after the action. The benchmark measures the full round trip.

## Combined background build, 29 November 2026

On an Apple silicon Mac running macOS 27.0.1, the shared build at `98deaa5`
was compared with `aa38bce`, which adds the two native patches from PR #25 at
`59545f2`. Each build ran 12 measured clicks per method at each size, after
four warm-ups. All 144 measured clicks landed once in the selected background
window, and every reply showed the new count.

| Additional controls | Element ID, shared → combined | Coordinates, shared → combined |
| ---: | ---: | ---: |
| 0 | 475 → 471 ms | 372 → 369 ms |
| 1,400 | 860 → 863 ms | 704 → 699 ms |
| 9,999 | 1,784 → 1,805 ms | 1,272 → 1,281 ms |

Times are medians from command to confirmed reply. In the combined build, the
small fixture itself registered the click after 131 ms by ID and 89 ms by
coordinates. For the largest fixture those values were 1,060 and 582 ms.

In a separate background fixture, a field after a group of 4,000 controls was
absent from the shared build's printed state. The combined build put the field
on the fourth line. Both builds could find it by name. The combined build also
kept both background windows discoverable with slow child roles, refused a
button covered by a sheet, and delivered Cancel to the sheet.

The combined build sent one Command-N to a fixture that launched with no
windows. Its menu handler ran once, created one window and kept the keyboard
with the original app. Closing an existing last window is a separate failure.
With a retained closed NSWindow, the first `state --full` returned
`needs_front` or `window_not_open` on all four combined runs and all three
shared runs. Releasing the fixture's reference sometimes allowed the full
scenario to pass. A retained-window probe still returned an error after
1.4 seconds of added waits. Reproduce with `scripts/scenarios/scenario
closed-last-window` on the acceptance account. This remains open alongside
the windowless reporting work in PR #24.

[Combined macOS build](https://github.com/AlmanacCode/front-desk/actions/runs/46274991393)

## Sheets that open during a click

A background AppKit fixture appended a sheet while Front Desk read the last
role in a 3,300-control window. On build `aa38bce`, opening the sheet during
the final scan delivered the press to the covered button. The fixture recorded
that its sheet was attached inside the button's own action handler. Earlier
attachment points already refused the press.

On `bc911ee`, the window's changing child list is read again. Across two runs
at each of three attachment points, all six clicks returned `element_covered`
and the underlying button received zero presses. Both no-sheet controls
passed in each run. The fixture and its sibling stayed in the background.

Reusing the click rectangle for the cursor center reduced frame getter calls
from 20 to 14 per element click. On six clicks with a 15 ms fixture delay per
getter, median reply time went from 881 to 802 ms. The ordinary fixture went
from 478 to 475 ms.

The 9,999-control element-click median varied from 1.90 to 3.06 seconds on
the revised build. This run does not establish a large-window speedup.

[macOS build and tests](https://github.com/AlmanacCode/front-desk/actions/runs/46277101981)
