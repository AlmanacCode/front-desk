# Front Desk computer-use trials

Last observed on macOS 14.6, December 12, 2026. The unit of success is a completed task. An accepted event, a plausible screenshot or an agent saying “done” alone earns no pass.

## Results from this Mac

| Task | Direct Front Desk | Model using Front Desk | Independent evidence or remaining failure |
| --- | --- | --- | --- |
| Calculate 7 × 6 | Passed | Codex CLI and MCP passed | Read the display in a separate call. Keep as a latency check. |
| Slack directory and back | Passed | Untested | People appeared, original view restored. No messages sent. |
| Read Calculator, append its value to a new plain-text checklist and save | Passed with recovery in a known folder | Failed a related one-value task with a different destination | Five lines matched native Codex bytes. The MCP agent kept 83 unchanged but could not reach the requested folder. |
| Switch between spreadsheet cells and sheet settings | Partial | Untested | A CSV opened in Numbers via macOS. The CLI screenshot showed the rows but accessibility search missed them. Stage Manager refused a point click. Confirm changed the actual sheet tab. Restored the original title. |
| Navigate a four-page PDF in Preview | Passed after prelaunch | Codex MCP passed twice | A cold file open brought Preview forward. Prelaunch helped but did not consistently preserve focus. Thumbnail Open returned an uncertain result. A fresh read, selected thumbnail and screenshot confirmed page four without replay. |
| Read a PDF in Preview, enter its quantity in Chrome, attach it and save a draft | Checked the result independently | Codex MCP passed three times in five calls each, 45.12, 43.187 and 39.69 seconds | Verified page four, quantity, Express, uploaded hash, unchanged source, exactly one save and no other button action. The original Chrome tab stayed selected. The first launch activated Preview for 7 ms. No activation was recorded on either subsequent run with random counts. |
| Public Python docs and Wikipedia | Passed | Untested | Followed a link to the standard library and Computer science respectively. Verified destination URL and heading, then returned to the exact original URL. |
| React TodoMVC | Passed | Codex MCP passed in three concurrent trials | Created one item in a disposable profile, completed it by label and verified completion after reload. |
| Background invoice, authenticated redirect, memo, receipt download and upload | Passed on a local fixture | Untested | Compared the saved bytes and the page's uploaded file contents. Playwright collected the download. Native Codex used the Mac file picker. |
| Keep typing in the original tab while editing another | Passed on a local fixture | Untested | Playwright typed into the original field. The draft and selected tab stayed intact. Separate takeover test stopped a second write in the controlled tab. |
| Same label in two profiles, restart one and target the disconnected one | Passed in Chrome for Testing | Untested | The extension popup stored the same label twice. Exact IDs selected each tab independently. Partial, ambiguous and stale IDs failed before opening anything. |
| Canvas stroke, horizontal and vertical scrolling, hover menu and HTML drop | Passed on a local fixture | Codex MCP passed in four calls | Verified ink, two scroll offsets, a trusted click and the moved order node. One additional model run completed the gestures but switched tabs. Twelve direct replays including screenshots did not reproduce it. Cause unknown. |
| Edit an order with a dropdown, formatted text and delayed save | Passed on a local fixture | Untested | Reloaded and read back the selected value and Unicode notes. A missing row action previously clicked Archive, and an overlay previously received the click. Both now refuse and leave the page untouched. |
| Native coordinate drag | Dedicated-account scenario exists | Untested | Run `drag-and-pixels`. Do not infer Finder or cross-app drop support. |
| Desktop and window management | Partial | Untested | App selection, exact window binding and background launch exist. Shadow Display hosts eligible launches. No general Mission Control or Spaces controller has been verified. |

Front Desk Settings → Connections → Browser shows connected profiles and links to setup. The extension works in profiles where it is installed. Browser preferences, extension installation, permission prompts and Chrome internal pages are separate from ordinary website automation.

## Concurrent work and editing

In three guided runs, three real Codex MCP sessions shared one temporary headless
Chrome for Testing profile. The fourth tab received 400, 448 and 292 synthetic keystrokes,
pointer motion and scrolling. No tab activation was recorded during any of these runs.
The slowest agent took 89.26, 99.93 and 65.37 seconds. This measures tab isolation.
Physical Mac input, desktop focus, other harnesses and the native Codex extension
need their own measurements.

- Excalidraw saved 15 labeled rectangles, 12 directed bindings and three row groups.
  Policy moved down 40 pixels. All three downloads decoded to nonblank PNGs. These
  runs used the website's download path. With the default save picker the scene
  passed but the expected PNG was missing despite the model reporting success.
- TodoMVC retained three items and two completions after the verifier reloaded.
  An agent's keyboard shortcut alone did not establish that the page reloaded.
- The local board recorded a signature, a hover-menu receipt, two scroll axes
  and an HTML drop. A separate earlier run switched tabs, as noted above.
- In Preview a model rotated pages two and three of a generated PDF, then saved.
  Independent parsing verified all four page texts and rotations 0°, 270°, 180°, 0°
  in 68.24 seconds including model time. Reordering via thumbnail drag failed
  with the window in the Stage Manager strip. No successful foreground drag was verified.

See the [full test catalog](TRIALS.md) and [run instructions](README.md).

## Save panels and a three-app trial

On macOS 14.6 a real TextEdit Save panel opened its Where popup through a
menu path and took keyboard focus while Chrome stayed visible. Dismissing the
sheet restored keyboard ownership. Build 148 refused that menu path before it
opened. Keyboard ownership was also observed away from the front app with an
expanded sheet and no open popup. The menu fix alone cannot guarantee isolation.

One Codex MCP run read a random carton count in Preview, saved a three-line
UTF-8 manifest in TextEdit, attached it in a local browser form and saved one
draft. All 13 outcome checks passed in 76.36 seconds of agent time and nine
calls. The other same-named file and the source PDF were unchanged. During
fixture setup TextEdit came forward for 8.6 seconds before Chrome was restored.
That is a background failure. The manifest was an existing file. Choosing a new
folder in a Save sheet remains open.

## Next adversarial trials

Use disposable accounts and original fixtures. Repeat each task through the CLI, a fresh agent over MCP, and native computer use on equivalent starting data. Save a failure trace even when a later attempt succeeds. Report cold launch, warm action time, wall time including the model, tool calls, interventions and foreground changes separately.

| Priority | Workflow | What must be checked |
| --- | --- | --- |
| 1 | Save into a nested folder with spaces and Unicode. A sibling folder contains the same filename. | Read exact path and bytes. Check the sibling hash. Cancel replacement on conflict. Never resend an uncertain Save. |
| 1 | Move a file between two Finder windows, then drag it into a browser attachment drop zone. | Verify source and destination counts, file hash, upload preview and cancellation. Never send the draft. |
| 1 | Import duplicate rows into Numbers, filter, edit a formula, export CSV and reopen it. | Compare actual typed cells and computed totals. Reject a changed selection or sibling sheet. |
| 1 | Start a browser while a person types in another app. Repeat with an existing profile, two windows and a sleeping tab. | Record keyboard owner, activation, selection and text continuously. A switch followed by restoration still counts. |
| 1 | Book a mock trip using an autocomplete, duplicate seat labels, date picker, lazy list and late confirmation. | Exactly one reservation in the test server. Repeat with an error after submission and check for duplicates. |
| 1 | Web editor with rerendered fields, rich text, nested frames, open shadow roots and a modal over a button. | Verify persisted values after reload. Never click through a modal or type into a sibling frame. |
| 2 | Reorder slides in Keynote. Shift-select a range, Option-drag a copy, drag a resize handle, undo, export PDF. | Compare slide order, count and exported page content. Track pointer capture and modifier release. |
| 2 | Annotate Preview, zoom, rotate, search, select text across pages and export a copy. | Verify selected page, notes and output PDF. Preserve original bytes. |
| 2 | Exercise context menus, double and triple click, long press, freehand paths, smooth pan, pinch zoom, rotate and swipe back. | Record gesture sequence, visual effect and pointer ownership. Test both app-native and browser surfaces. |
| 2 | Switch Spaces, full screen, minimize, reconnect an external display and change scaling mid-drag. | Keep the same window identity, reject stale pixels and preserve the person's Space. Use a dedicated test console. |
| 2 | Two agents use sibling windows. Stop one during a drag, crash a renderer and disconnect the browser bridge after upload. | Never finish a stopped drag on a new tab. Recover reads only. Check neither agent acts on the other's window. |

## Reproducing

See [the benchmark guide](README.md) for real browser, CLI and model runs. [The native scenarios](../scenarios/README.md) include controlled fixtures, fault injection and assisted desktop cases. A scenario present in source does not count as a live pass.

## Endurance and resource measurements

Chrome for Testing 160.0.8195.19, macOS 14.6, Dev build 147, December 12, 2026.
The 30-minute run used three scripted MCP sessions. Each changed a distinct
memo, toggled a checkbox and read the title. All 5,985 transactions passed in
1,995 rounds with an 89.7 ms median per transaction. The fourth tab retained
all 1,995 typed characters while the pointer moved and scrolled. No tab
activation was recorded. Every round deliberately paused for 800 ms after
verification. This is a correctness test under sustained use, not maximum throughput.

- Earlier runs stopped on false takeovers. At the failure, a trusted injected
  click's timestamp differed by 1 ms. Event age now translates between Chrome's
  page and wall clocks. Separate click, key and wheel takeovers interrupted
  the pending write in the controlled tab. One intermediate run stopped after
  roughly 12 minutes on a combined draft or selection assertion. Its cause
  remains unknown. The final run measured each condition separately.
- Five-second physical footprint samples for Dev plus seven helpers started at
  69 MiB, peaked at 79 MiB and ended at 78 MiB. CPU averaged 18% of one core.
  Chrome including the extension and GPU grew from 632 to 851 MiB, peaking at
  857 MiB. Its CPU averaged 35% of one core. The extension renderer settled near
  89 MiB. The three edited page renderers grew from about 27 to 64 MiB each.
  Browser growth needs investigation. These numbers exclude the model.
- Two runs of 100,000 unique arithmetic evaluations in one release-mode JS
  worker ended at 179 and 172 MiB before draining temporary objects on every
  request, then 14.2 and 14.0 MiB with the change. The JS variable persisted.
  This isolates one worker and does not measure total app savings.
- Two 1,000-read tests had medians of 1.89 and 3.26 ms for warm title reads.
  A 200 × 90 crop contained the actual ink stroke. The board also verified a
  four-point Shift drag with a 120 ms initial hold and pointer capture release.
