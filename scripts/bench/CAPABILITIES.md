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
| React TodoMVC | Passed | Untested | Created one item in a disposable profile, completed it by label and verified completion after reload. |
| Background invoice, authenticated redirect, memo, receipt download and upload | Passed on a local fixture | Untested | Compared the saved bytes and the page's uploaded file contents. Playwright collected the download. Native Codex used the Mac file picker. |
| Keep typing in the original tab while editing another | Passed on a local fixture | Untested | Playwright typed into the original field. The draft and selected tab stayed intact. Separate takeover test stopped a second write in the controlled tab. |
| Same label in two profiles, restart one and target the disconnected one | Passed in Chrome for Testing | Untested | The extension popup stored the same label twice. Exact IDs selected each tab independently. Partial, ambiguous and stale IDs failed before opening anything. |
| Canvas stroke, horizontal and vertical scrolling, hover menu and HTML drop | Passed on a local fixture | Codex MCP passed in four calls | Verified ink, two scroll offsets, a trusted click and the moved order node. One additional model run completed the gestures but switched tabs. Twelve direct replays including screenshots did not reproduce it. Cause unknown. |
| Edit an order with a dropdown, formatted text and delayed save | Passed on a local fixture | Untested | Reloaded and read back the selected value and Unicode notes. A missing row action previously clicked Archive, and an overlay previously received the click. Both now refuse and leave the page untouched. |
| Native coordinate drag | Dedicated-account scenario exists | Untested | Run `drag-and-pixels`. Do not infer Finder or cross-app drop support. |
| Desktop and window management | Partial | Untested | App selection, exact window binding and background launch exist. Shadow Display hosts eligible launches. No general Mission Control or Spaces controller has been verified. |

Front Desk Settings → Connections → Browser shows connected profiles and links to setup. The extension works in profiles where it is installed. Browser preferences, extension installation, permission prompts and Chrome internal pages are separate from ordinary website automation.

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
