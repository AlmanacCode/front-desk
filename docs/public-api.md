# Public API

Front Desk follows [Semantic Versioning](https://semver.org). Agents learn its commands from a
skill and from habit, so whatever an agent reads or types is the public API. A change that breaks
any of it is a major version; additions are minor; fixes are patches. Until 1.0, a breaking change
bumps the minor version and is listed first in [CHANGELOG.md](../CHANGELOG.md).

## Public

| Part | Where it is defined |
|---|---|
| **The CLI grammar**: command names, their arguments and options, the batch form (one command per line on stdin), `--json`, and `computer js` with the `computer` object's names | `computer --help` (`Sources/computer/HelpText.swift`) |
| **The state text**: the window header, element lines (`<id> <role> (<states>) <title> Value: … Placeholder: … Secondary Actions: …`), the diff format (`~` changed, `+` added, removed IDs by range), the focus and selection line, and that element IDs never repeat within a conversation | `Sources/Core/StateText.swift`, `Sources/Core/ElementText.swift`; goldens in `Tests/EngineTests/Goldens` |
| **Exit statuses**: 0, 64, 69, 75, 77, 80, 81, 82 and their meaning | [problems.md](problems.md#exit-statuses) |
| **Problem types**: every `type` name and its category | [problems.md](problems.md#types) |
| **Environment the CLI reads**: `T3CODE_THREAD_ID`, `CODEX_THREAD_ID`, `CLAUDE_CODE_SESSION_ID` as the conversation's key | `Sources/Wire/SessionKey.swift` |

Adding a command, an option, an element field, a Problem type or a JSON field is a minor change.
Renaming or removing one, changing a sentence of the state text, or moving a problem to another
category or exit status is a major change.

## Not public

- **The wire protocol** between `computer` and the app (JSON-RPC over the unix socket, and the
  code-mode runner's channel). The CLI and the app always ship together in one bundle, and the
  first message checks they match (`version_mismatch`). It becomes public, with its own version,
  when a second client exists.
- **`detail` text** of a problem, and the wording of help text: they may improve in any release.
- **The engine** and everything about it: its version, its tools, its output.
- **Files under `~/Library`** the app keeps, and the layout inside `Front Desk.app`, except
  `Contents/Helpers/computer`, the command setup links onto your `PATH`.

## MCP code mode

In Front Desk Settings, turn on **Front Desk code mode in Codex**, then restart
Codex. The switch is off by default. Setup adds the marked `front_desk` server to
`~/.codex/config.toml`. Turning the switch off or removing Front Desk takes out
that section. Codex's built-in computer-use tool can coexist with it.

`computer mcp` serves `js` and `js_reset` over stdio. Clients that manage their
own servers can launch the installed `computer` with the single argument
`mcp`. It uses the same JavaScript runner as `computer js`. The server process
keeps its verified host connection open between cells. Each cell gets its own
deadline, and the host checks Stop and input safety on every call. A lost reply
can follow a real action, so inspect the app before repeating the action.

Variables and app bindings persist in the conversation (or in the stdio
connection when the client exports no conversation ID). `js_reset` clears the
variables. `js` accepts `code`, an optional `title`, optional `pdf` and `pdfOutput` paths and an optional `timeout_ms`
(30 seconds by default, at most 55 seconds).

Code mode exposes compatibility aliases such as `getAXState` and `getScreenshot`.
Start with `const app = await cua.getApp("Calculator")`. Use IDs from its tree,
batch the known actions, then call `await app.getAXState()` to verify the result.
Reads emit by default. Pass `{emit: false}` to work with a read in code or use
`nodeRepl.write(value)` to print a computed value. `getScreenshot()` returns
JPEG bytes in a `Uint8Array` and emits an image block. `getAXStateAndScreenshot()`
returns both. JS calls are synchronous and also work with `await`. Command errors
carry a short `.type` such as `element_gone`.

A document title binds a handle to that window. For example, after
`const a = cua.getApp("First.pdf")` and `const b = cua.getApp("Second.pdf")`,
`a.menu("File > Export…")` still targets First.pdf. A successful
`a.window(title)` changes only that handle. Do not reuse a sibling's element IDs.
When a window closes, select another window explicitly. An app selected by
process or app name can still follow newly opened windows.

Native element arguments accept canonical decimal strings from the tree,
such as `app.setValue("44", "0012")`. The value stays text. Use numeric IDs
for `typeText` and `pressKey` to distinguish the target from the text or key.

The compatibility surface covers macOS app operations. `click` and `scroll`
accept element IDs or screenshot pixel pairs. `typeText` and `pressKey` can use
the current focus or an explicit element ID. Positive press durations and browser
tabs are outside this surface.

### Saved PDFs

Attach one absolute path via the MCP `js` argument `pdf` or the CLI. The host reads a snapshot
on first use in that call. It never opens Preview. The Preview block setting also applies here.
Use a regular local, unencrypted PDF of at most 32 MiB. The path is not a JavaScript argument.

```sh
computer js --pdf "/tmp/Invoice.pdf" 'computer.pdf()'
computer js --pdf "/tmp/Invoice.pdf" --pdf-output "/tmp/Packet.pdf" 'computer.pdf({pages:[3,1],rotations:[90,0],export:true})'
```

For a lasting copy, supply the exact new path with `pdfOutput` alongside `pdf` (CLI
`--pdf-output` alongside `--pdf`). The enclosing folder must already exist on a writable local
volume outside the session cache. Use a visible .pdf filename and no symlinks. One successful
`export:true` writes the file and returns `temporary:false`. A read alone never saves a file.
Without a destination the copy is temporary. The host never picks another name or replaces a
file. On `file_exists` or an uncertain result, inspect the destination before doing anything else.

Every read returns the source `sha256`. Pass it as `ifMatch` when exporting on a later call.
If the newly attached bytes differ, `file_changed` stops the operation before a write.
Export returns the **output** `sha256`. Reattach that path and compare hashes before an
authorized upload. To copy the original unchanged, use `{pages:"all",export:true}`. This
preserves the entire file, even when the initial read only listed 12 pages.

- `computer.pdf()` and `cua.pdf()` return the source `pageCount`, the first 12 `pages` and a
  `nextPage` number when more remain. A page has `page` (one-based source number), `rotation`,
  `text` and `truncated`. Text is limited to 12,000 UTF-8 bytes per page and 100,000 per request.
- Select 1–100 source numbers with `pages`. Order and repetitions matter. `export:true` requires
  explicit pages and adds `path` and `temporary`. Optional `rotations` are relative clockwise
  turns in multiples of 90 degrees, one per exported page. Returned rotations include those turns.
  Rebuilding pages does not guarantee preservation of document-level forms, outlines or signatures.
- For a scanned page use `{pages:[2],scan:true}` alone. It emits one JPEG and returns `imagePath`
  and `ocr:true`. Verify recognized text against the image before relying on it.
- Generated files share a 32 MiB allowance per evaluation. Temporary paths expire on host restart
  or after 30 minutes of session inactivity. An agent may retain returned data in variables.
  Attach the exported path on a new call to inspect it. The source is never overwritten.
- `cua.getApp("/absolute/file.pdf")` selects an existing Preview window by document URL. Use this
  to see unsaved edits. A missing or ambiguous match returns `window_not_found` without a launch.

## Attaching a browser export

For an authorized transfer between two tabs in one session and profile,
use the control that actually starts the download. The following example
assumes that the destination confirms uploads with a “Stored” status.

```js
const source = computer.tab(sourceId)
const destination = computer.tab(destinationId)
const file = source.download("Export")
const receipt = destination.upload("Receipt", file, "Stored")
```

`download` clicks once and waits up to five seconds for a single completed
transfer within the call budget. It returns a short-lived file reference.
For keyboard exports or slower sites, compare `source.network()` before and
after. Use the new completed `DOWNLOAD` entry's `file` field. The CLI shows
the same reference in `computer tab network`. Use it wherever an upload
accepts a path. Never guess from a filename or repeat an uncertain export.

The extension needs Chrome's downloads permission. It queries the exact URL
of a download seen on an attached tab. Redirects, multiple history matches,
private browsing and unsafe downloads cannot produce a new reference.
The host keeps up to 40 references per session and profile, checks the file
revision again before dispatch, and clears references at session end. A
completed transfer without a file reference cannot be attached this way.

## Keyboard diagnostics

`computer --json doctor` reports current keyboard ownership in `safety.keyboard`.
If Front Desk has confirmed a completed transfer to a watched background
app's shared panel, `safety.panelFocus` also reports `count`, `lastMilliseconds`
and `longestMilliseconds` since this host launched. The durations measure
the interval between notifications. They do not say whether a key was typed.
An absent summary means no completed transfer was confirmed.
