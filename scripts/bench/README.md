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
