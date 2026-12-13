# Unattended Mac trials, December 12, 2026

Claude Code ran with the Sonnet alias through the signed Dev app's MCP tool on
macOS 14.6. The CLI reported Sonnet and Haiku usage. Every scored agent call
went through Front Desk JavaScript. No Codex model performed a scored task.
Separate checks read the files, browser storage, activation events and selected
controls. The trials used disposable data. This small sample does not establish
parity with another product.

## What changed

A rejected shortcut opened a takeover request in Preview. The model found a
toolbar control anyway, leaving a request that could cause a second rotation.
Code mode cannot wait for the person's answer, so it now returns the refusal
directly. The interactive CLI keeps its handoff. Across two further reorder
attempts, the original one prompt fell to zero and the drag still failed.

A quoted upload ID was treated as a label, causing a 3.5 second timeout.
JavaScript batches now use the same ID parser as individual calls. An invoice
test uploads through the quoted button ID alongside a static label of the same
name and verifies the bytes. Chrome also exposes per-tab download completion
and byte counts through the existing network log. A click alone never proves
that the file was saved.

## Concurrent Chrome

Four runs used a temporary headless Chrome for Testing profile with the native
save picker API disabled. Two three-agent runs and two four-agent runs passed
all 14 task instances. The simulated owner kept all 864 characters, with zero
tab activations while typing, moving the pointer and scrolling. These checks
cover browser focus. They do not establish Mac-wide hardware input isolation.

| Run | Longest agent (s) | Calls | Output tokens | Owner keys | Peak Dev RSS (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Initial three | 48.417 | 25 | 7,580 | 217 | 215 |
| Repeat three | 38.786 | 24 | 6,850 | 161 | 229 |
| Four | 55.051 | 37 | 10,157 | 245 | 226 |
| Four with download events | 53.917 | 37 | 10,569 | 241 | 315 |

A fifth run kept the native picker API enabled. Three of four tasks passed.
The diagram scene passed every check but produced no downloaded PNG. The
agent saw no completion event and stopped after one export attempt. The
owner kept all 199 characters with zero tab activations. This took 45.014
seconds, 35 calls and 9,472 output tokens. Combined, the five runs passed
17 of 18 browser tasks, with 1,063 simulated keystrokes preserved.

The larger Excalidraw task used a text specification with gesture hints.
Both four-agent runs had 20 labeled rectangles, 16 correct bound arrows, four
groups, a 40-pixel offset, a wider final node and one nonblank PNG. Geometry
checks establish the final scene, not the exact sequence of edits. The other
agents edited and reloaded TodoMVC, signed and dispatched on a local board,
and opened a local modal with duplicate Edit controls, replaced rich text,
uploaded the correct same-named CSV, saved once and downloaded a matching
receipt without submitting. The last download-only run confirmed the PNG's 93,502 bytes in
Chrome. Its aggregate token counts were 82 direct input, 96,855 cache creation,
603,733 cache reads and 10,569 output.

The 1,000 warm MCP title reads had a 1.05 ms median. Dev RSS went from
322,144 to 273,312 KiB. This is a cheap repeated read. It excludes model
latency and says little about complex gestures. RSS sums all Dev processes
including concurrent native work and idle runners, excludes Chrome and Claude
and can double count memory. A separate post-run physical footprint sample
was 231 MiB across 16 processes, rising to 304 MiB across 23 processes
after more sessions. Named sessions retain variables for up to
30 minutes plus a sweep interval. Measure isolated long runs before attributing
a change to a leak or claiming a memory improvement.

## Native and cross-app

- Four PDF to CSV to local draft runs got all artifact checks right. The first
  two activated TextEdit during setup. Opening TextEdit through Front Desk
  before handing it the CSV gave two clean runs at 39.034 and 27.999 seconds.
  No Preview or TextEdit activation or keyboard exception was recorded during
  those runs. Sampling can miss brief interruptions. The latter used 10 calls
  and 2,460 output tokens. The verifier checked exact formulas and reserve,
  the untouched sibling, attachment SHA-256, unchanged PDF, shipping choice,
  single save and no other action. No message was sent.
- An independent Google Sheets import of the 575-carton result calculated
  6,900 gross, −696 reserve and 6,204 net. The test sheet was trashed.
  The connected browser required sign-in. Interactive Sheets sorting,
  filtering and charting remain unverified.
- Preview passed a rotation-only run in 21.538 seconds. Export to a custom
  directory blocked at the folder picker. A separate export to Downloads
  passed in 14.992 seconds. Combined rotation and export passed once in two
  attempts (32.408 seconds). Save was disabled in the failed run. The checker
  compares extracted text and rotation on each page of the exported PDF.
- Preview reorder failed three times (61.067, 31.487 and 28.999 seconds).
  The thumbnail drag did not change the saved page order. The model stopped
  on uncertain delivery. The output stayed in its original sequence.
- Three Finder trials with filtered output failed. Two stalled finding the
  fixture in column view. Explicit find reached the correct file on the third,
  but rename required foreground. The five input files stayed intact.
  Compression and nested moves remain unverified.
- Two Numbers attempts could read the CSV screenshot and neither could select
  the table on the background desktop. The model could calculate the top
  values verbally. No spreadsheet edits or chart earned credit.

## Background export follow-up

With the native picker available in Chrome, Excalidraw chose its save path
by detecting the Open picker. Removing only Save caused an error. The new
`--prefer-downloads` option hides both APIs for the initial document of a
new background tab at the requested origin. This lets Excalidraw download
the PNG itself. Independent checks found both APIs in the owner and sibling
tabs and again after reloading the export tab.

Two fresh headless Chrome for Testing profiles using Dev build 152 passed
all eight Claude tasks above, including both 20-node exports. All 526 simulated
keystrokes arrived with zero tab activations.

| Run | Longest agent (s) | Calls | Output tokens | Owner keys | Peak Dev RSS (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: |
| First | 52.954 | 33 | 9,837 | 235 | 161.5 |
| Repeat | 64.769 | 36 | 10,381 | 291 | 163.9 |

A separate 1,000-read MCP check had a 1.44 ms median. One physical memory
sample during the repeat measured 132 MiB across Dev processes and 884 MiB
across Chrome processes. This excludes model and benchmark clients. It does
not measure idle retention.

## Thirty-minute endurance and idle retention

On signed Dev build 152, three scripted MCP clients completed 2,021 rounds
in 30 minutes in headless Chrome for Testing. The 6,063 fill, toggle and
read transactions took a median 76.5 ms each. Every memo and checkbox matched
on every round. All 2,021 simulated owner characters arrived, with no tab
activation. These clients used fixed commands, without model latency.

Physical footprint samples tracked the three active JavaScript workers
separately. Together they went from 32.7 to 40.7 MiB, peaked at 41.0 MiB
and all exited on disconnect. This run does not establish a long-term
plateau. Ten workers from previous trials held 106.8 MiB before expiring.
A separate named session preserved its value across a reconnect, held
7.2 MiB idle and was gone by 30 minutes 26 seconds. On reconnect it reported
the idle reset and the old variable was undefined. In a separate isolated
worker, 100,000 arithmetic evaluations succeeded in 15.7 seconds, ending
at 12.8 MiB.

Claude supplies a conversation ID even with session persistence disabled.
The benchmark now assigns each disposable run its own UUID and resets its
JavaScript state on exit. Three concurrent Claude trials left no new workers
and preserved a fourth session's value. A forced timeout after eight calls
also left no worker. The four-agent browser repeat passed all four tasks
in 75.2 seconds for the longest agent, with all 341 owner characters and
zero tab activations. The separate scripted browser checks also reset their
own disposable CLI session. Normal client retention is unchanged.

## Preview drag follow-up, December 13

On macOS 14.6 a disposable AppKit window at (250, 240) received a drag
starting at (315, 344) instead of (65, 104). The release reached the intended
(179, 184). The old driver also delivered an extra off-window press and
release. The new driver stamps each event in window coordinates and removes
that extra click. On the same window the down and up now match the request.
The first diagnostic app launch activated itself and was closed before any
input. Subsequent measurement used a background launch with an activation
observer and no activation during the measured gestures.

On signed Dev build 155, eight warm MCP drags with the original 500 ms path
had a median wall time of 1,412 ms. Eight with the 160 ms path took 1,007 ms.
All 16 matched both endpoints in the receiving window. The test did not
require a system drop session. It does not measure PDF completion time.

Claude Code used only Front Desk MCP on fresh four-page files. During the
first eight runs the harness detected no Preview or TextEdit activations,
and all 376 agent-phase keyboard samples belonged to the owner. The largest
five-second Dev footprint sample was 139.7 MiB, excluding Preview and Claude.

- Both combined rotate and reorder trials passed (39.940 s and 31.622 s,
  the latter with the shorter path). Both saved the order 1, 3, 2, 4 with
  rotations 0°, 180°, 270°, 0°. The verifier read each PDF independently.
- Only one of six reorder-only trials saved the requested order. It showed
  page four but had no selected thumbnail after saving, so none passed every
  check. Two trials hit an off-screen refusal. An agent tried Raise on the
  first refusal. Later trials explicitly disallowed raising and the product
  now tells agents to use element IDs or leave the step blocked. Three
  other files retained their original order.
- Preview can keep reporting the old page text through Accessibility even
  when the thumbnails and the saved PDF show the new order. Check displayed
  content, avoid repeating an uncertain drag and select the final page after
  saving.

The ninth trial added export. All file and view checks passed in 48.175 s.
Both original and copy had the correct text and rotations. No Preview or
TextEdit activation was recorded, but 11 of 92 keyboard samples failed.
The old monitor kept only a count, so it cannot tell lost focus from limited
visibility into keyboard ownership. Subsequent monitoring records the state
and relative time of each exception. A tenth reorder-only run left the
original order unchanged with no activation or keyboard exception.

Overall, four of ten Claude trials saved the requested page order and two
passed every check. Neither accurate event coordinates nor the successful
combined workflow guarantees a reliable drop in a fresh, unedited PDF.

## Preview keyboard ownership, December 13

In a repeat of the export workflow, Preview stayed behind the foreground
app but the keyboard went elsewhere for 5.22 s (10 of 64 samples). The
window server reported a shared macOS process, ViewBridgeAuxiliary. Its
focused accessibility element identified Preview only after the dialog
started opening. Front Desk now checks that association off the event tap,
rechecks the foreground, current focus token and watched apps, and releases
the matching token. It abandons an unknown client after one second.

During development, 20 controlled Export openings on the same disposable
PDF all returned keyboard ownership before Cancel. The median notification
interval was 56 ms and the maximum was 91 ms. Two fresh Claude attempts
recorded 182 and 198 ms. One saved the correct copy and the other found
Save disabled. A different trial opened the View menu and left the keyboard
in Preview for 73 s until the menu was dismissed. The notification named
the same helper but the actual keyboard holder was Preview. Front Desk now
checks that direct owner too. Ten subsequent background menu openings and
cancellations all returned focus before cancellation, with no app activation.
One separate setup attempt using macOS open -g on a running Preview activated
the app. That attempt failed isolation and is excluded from those ten.

On the final signed Dev build, a fresh Claude run rotated two pages, saved,
read page four and exported a matching copy in 32.651 s. Neither app activated.
All 63 agent keyboard samples looked clean, but process notifications recorded
a roughly 100 ms transfer. The monitor now reports these events separately.
No physical typing was tested. Another run added a page swap. The drag
from (76, 410) to (76, 218) went from the selected third thumbnail to
the gap above the second, but the saved order stayed unchanged. Claude
stopped without repeating the drag.

Two more fresh exports on this build took 51.173 and 31.169 s. Both originals
were correct. The first had Save disabled, and the second produced a matching
copy. Each had one keyboard exception, with notification intervals of 655 and
625 ms respectively. Across the four final agent runs there were no Preview
or TextEdit activations. Peak sampled physical footprint of the Dev processes
ranged from 132 to 153 MiB, sampled every five seconds. This is too short
to assess retention.

Comparing the first accessibility snapshots of five export sheets across both
builds, Save was disabled before the filename changed on both attempts where
Preview had restored a second disposable PDF. All three single-document
attempts had Save enabled and exported correctly. The association needs a
controlled multi-window check.

## Preview with two documents, December 13

The previous disabled Save buttons correlated with restored windows. Two
fresh two-document controls exported successfully on the prior build, with
the archive opened both before and after the target. Window count alone
does not explain the disabled buttons. A separate attempt to restore an
archive reopened only the new PDF. The original disabled Save case remains
unexplained.

A direct File > Export command targeting the other document was refused
while Preview still named the first PDF as main and focused. Preview can
also initially expose a disabled Export As… menu instead of Export….
Setting the main window sometimes only changed window order. A separate
AppKit notification changed reported activation without validating the menu,
so that approach was removed. Selecting a different thumbnail on the target
refreshed the menu in a controlled run. Front Desk now checks both document
IDs before dispatch and tells the agent when it cannot confirm the target.

On signed Dev build 157, five independent Claude sessions alternated
between two open, unedited four-page PDFs. Each requested the document
behind the current one, directly through File > Export without a preliminary
click. All five sheets attached to the requested document. Both source
hashes stayed unchanged. Text and rotation on every exported page matched
the intended source, including its distinct final count.

Five more Claude sessions launched Preview anew with an archive, rotated
two target pages, saved, returned to page four and exported. Both opening
orders were exercised. All originals and copies matched expectations and
the archive hashes stayed unchanged. No trial activated Preview or TextEdit
or requested a handoff. Each called Export once.

| Workflow | Correct files | Median (s) | Peak sampled Dev footprint (MiB) | Keyboard exceptions |
| --- | ---: | ---: | ---: | ---: |
| Alternate existing windows | 5/5 | 13.688 | 83.5 | 0/134 |
| Fresh launch, rotate, save, export | 5/5 | 34.763 | 143.2 | 1/319 |

The third fresh launch failed the keyboard check. Process notifications
showed temporary keyboard transfers in every run, lasting 45–57 ms for
existing windows and 66–113 ms for fresh launches. No physical typing was
tested. Footprint samples every five seconds cannot rule out shorter peaks
or long-term growth.

The same check now covers application shortcuts. In the subsequent build,
Command-L on a fresh launch returned a foreground refusal. Neither source
changed. After navigating away and back within the same disposable document,
Preview reported enabled menus. Claude then used Command-R on the other
document and Command-L on the first. The selected pages were respectively
page three and page one. Independent PDF reads verified 90° and 270° and
each neighboring file stayed byte-identical during the operation. There
were no sampled keyboard exceptions or foreground activations in those two
runs. The cold shortcut refusal remains open.

After extending the check to shortcuts, five more direct Claude exports
alternated between the two rotated documents. All five had correct files
(median 13.254 s, peak 120.4 MiB, one exception in 130 keyboard samples).
Five new launches also passed all file checks and the additional archive
check for page one with no unsaved edits (median 34.264 s, peak 145.2 MiB,
two exceptions in 335 samples). One immediate cleanup attempt after an
agent exited reported its window still in use. The refusal confirmed no
action ran. After verifying the session had ended, cleanup succeeded.

Across both builds all 20 exports matched in pypdf and PDFKit (80 exported
pages). All ran Export once with no activation or handoff request. Four of
918 agent samples saw keyboard ownership elsewhere. The faster notification
monitor recorded transfers in all 20, ranging from 36 to 113 ms. Passing
the artifact checks does not establish uninterrupted typing.

## Preview keyboard transfers and document handles, December 13

Signed local Dev builds on macOS 14.6 used two disposable four-page PDFs.
The first three pages matched, and only the final carton counts differed
(350 and 351). Each export had a unique name. Claude used only MCP js.
These were warm windows. During a separate fixture setup, Preview briefly
activated when both files opened. The first direct File > Export… was
refused without delivery. Preview showed disabled “Export As…” instead.
Reselecting page one did not help. Moving to page two and back restored
the menu. The launch and first refusal are excluded from the warm results.

A read-only reproduction bound A and then B in one JS session. Reading
A, B, A returned B, B, B. After the change all eight reads matched across
explicit title selection, independent window switches and silent bindings.
A document handle now remembers its window even when the title changes.
In another trial a fresh MCP client could act 311 ms after a Claude trial
returned. Ending a connection while its named agent still ran correctly
kept the window reserved.

| Claude workflow | Correct exports | Median per session (s) | Peak Dev footprint (MiB) | Keyboard exceptions |
| --- | ---: | ---: | ---: | ---: |
| Alternate one document per session | 20/20 | 13.604 | 151.1 | 2/538 |
| Use a field ID captured as text | 20/20 | 14.449 | 105.6 | 1/579 |
| Keep both handles and export both | 16/16 | 18.426 | 89.6 | 1/285 |
| Repeat after separating pending observations | 20/20 | 18.503 | 89.1 | 2/351 |

Three first-group sessions needed another call after passing a quoted ID.
All 20 text captures worked directly on the next build. One agent tried
to select the export sheet as a separate window, received a refusal and
continued on the document. The doctor count rose by one on every export.
Compared with the independent notification monitor, the median absolute
duration difference was 0.7 ms and the largest difference was 15.4 ms.

Every warm export still moved keyboard focus briefly. In nine earlier
probes the shared helper gave no usable window or activation notification
that identified its client before the grant. The guard waits for a 350 ms
gap before likely dialog commands and checks again before dispatch.
Tests used simulated key timing. No physical typing was injected, so
uninterrupted typing remains unproven. Five-second footprint samples cover
Dev processes only. Host restarts and different counts of idle workers
make the memory figures unsuitable for inferring savings.

Across these 58 Claude sessions, pypdf and PDFKit verified all 76 exports.
All 304 pages rendered identically to their respective sources. There were
no takeover requests or observed activations during the scored runs. The
76 transfers lasted 35.5–103.5 ms (median 49 ms). On the instrumented builds
the doctor count matched all 56 transfers. The first group had three idle
JavaScript workers alongside the active one.

On the final build 150 alternating MCP reads matched both title and count
(median 35.2 ms, p95 38.8 ms). A click and a menu using a sibling's ID
both failed before delivery. A stale handle returned `window_not_open` after
close and the other document remained intact. Both close commands reported
`app_not_responding` despite the windows disappearing. Independent reads
confirmed each closure without a second click. Fix the post-action read
without making an unrelated window stand in for a closed document.

## Closing documents and protecting drafts, December 13

Claude used only Dev MCP on two disposable Preview manifests. Setup using
`open -gj` activated Preview once despite the background flags. The fixture
was hidden again before testing. This cold-start interruption is unresolved.

On the first candidate Claude matched the tracking numbers, read fourth-page
totals of 350 and 351 and closed the lower-count file in 15.004 s. The other
window remained on page one. On the cleanup candidate it checked and closed
the remaining file in 10.197 s. The close receipts named the correct documents.
A deliberate read on the retired handle returned `window_not_open`. Each
trace contained one click. Separate AX observations and file hashes confirmed
the closures and unchanged files. No activation, panel, keyboard exception
or takeover request was observed during the tasks (49 doctor samples plus
a 20 ms keyboard monitor). Sampled Dev peaks were 96.8 and 70.9 MiB.

In a separate sustained MCP run, 3,000 alternating hidden-window reads
returned the correct title and total. Median latency was 71.4 ms, p95
99.9 ms. Sampled Dev footprint peaked at 81.6 MiB. This did not measure
physical typing, cold start or savings from releasing a closed document.

In an isolated Chrome for Testing profile, a background close with a
beforeunload handler activated the draft tab and hit the 29 s caller deadline.
Waiting for the dialog and dismissing it still switched tabs. The extension
now checks for a handler in activated page contexts before explicit departures.
A handler can be passive, so a refusal indicates possible unsaved work.
Out-of-process child frames and page-initiated navigation remain unqualified.

On the browser candidate we tested a blocked close, ordinary close, owner input
before and during the check, a clean close in a sequence, reload, navigation,
history, explicit and automatic sequence closes, parallel close, a fresh
unactivated page and an activated child editor. All 13 cases passed in
separate disposable profiles. The mid-check test held the inspection reply
until simulated owner input arrived. An additional fill then refused close in
one MCP call preserved the memo and named the prior sequence in the failure
report. The normal state output still shows the value of the test field.

The 15-minute Chrome for Testing endurance run used three scripted MCP
clients in one profile, with other short tests in separate profiles. All
3,000 transactions matched the requested memo and checkbox, with median
88.9 ms. The simulated owner received all 1,000 characters with no tab
switches. For the 144 complete samples with ten Dev processes including
three active workers, combined worker footprint rose from 29.3 to 37.5 MiB,
and total Dev footprint peaked at 133.0 MiB. This excludes Chrome and the
model clients. This run used the earlier candidate and started before the
new departure checks. It does not establish a long-term memory plateau.

Ten Claude runs compared identical-looking invoice tabs in temporary
profiles (five with the new extension and earlier host, three with the
updated host and two after refining the interrupted close report). All preserved the pending memo and checkbox, removed only the
archive and left all 766 simulated owner characters intact. No owner tab
switch occurred. Each trace contained two close calls. The last nine
also verified the saved archive value before removal via an independent
page observer. Median model-inclusive runtime was 12.75 s.

The final host also passed six direct checks covering interrupted, protected,
ordinary and parallel closes. A pre-dispatch owner interruption reported
no dispatch. A sequence with possible previous edits still reported an
uncertain outcome.

Two separate Claude dispatch-board runs verified the ink on a signature
pad, a hover menu receipt, an HTML drag and drop, unchanged owner input
and no tab switch. Both runs used a local test site in a temporary profile.

## Saved PDFs without a Preview launch, December 13

Opening a disposable PDF from a cold start with activation disabled still
activated Preview once. The prototype reached the correct window in 2.29 s.
The branch removes that launch. Absolute PDF paths now select only an
already-open Preview window by its document URL. A hidden test window with
spaces, accents and a # in its path matched. Another file with the same
basename was refused, and the first path stopped matching on close. No
activation, keyboard exception or shared panel event occurred in those checks.

The new PDF attachment API works on the saved bytes with PDFKit. It produces
a temporary session copy. It does not save unsaved edits or prove thumbnail
drag-and-drop works. Independent checks with pypdf verified the sequence
6, 3, 6, 1 with rotations 90, 270, 0, 180 and the unchanged source hash.

With Preview quit, Claude Code used only the Dev MCP js tool in a temporary
headless Chromium profile. Two identically titled local forms needed distinct
identically named seven-page manifests. The first run took 21.44 s. The
received file bytes showed exactly the accepted pages in descending load order
with only the heaviest load turned clockwise. Both totals (1,255 and 1,068)
matched. Only the archive was checked and saved. Both source hashes and all
129 synthetic owner keystrokes were intact. No owner tab switch, activation,
keyboard exception or shared panel event was observed.

The host's on-device OCR read all 18 synthetic raster pages correctly for
received count, returned count and hold status (96 ms median, 423 ms maximum).
These were clean printed forms with no selectable text. Handwriting and
photographed receipts have not been qualified.

A 900-second run on the earlier signed candidate, before scan support and
the per-command file budget, completed 2,955 transactions in 985 rounds.
Three independent MCP clients read alternating manifests, filled distinct
background forms and toggled checkboxes. Every tenth round each exported
two pages. Independent checks verified 297 copies. Median request time
was 101.9 ms, p95 108.7 ms. The active field received 985/985 simulated
keystrokes with zero blur, activation requests or tab switches. No app
activation, shared panel event or keyboard exception (1,675 samples) was seen.

For 175 complete samples with ten Dev processes, the first and last twelve
samples had median footprints of 118.1 and 124.6 MiB (peak 125.2). Three
workers went from 33.7 to 37.6 MiB combined. Chromium, measured separately,
went from 645.8 to 773.5 MiB. This short run does not establish a plateau.

On the final signed Dev build Claude repeated the two-invoice workflow
in 28.02 s with 169/169 owner characters intact, no focus loss observed
and both uploaded copies verified. Claude also reconciled two six-page
image-only manifests in 14.95 and 12.24 s. It omitted held loads, subtracted
returns and sorted net counts, totalling 2,701 and 1,319. We verified decoded
image hashes, order, last-page counterclockwise rotation and source hashes.
The first verifier initially failed on the thousands separator. Rescoring
the existing file passed, without another export. Its activation report
was incomplete. The second had zero activation or panel events and zero
keyboard exceptions. CLI arguments and stdin both read the requested
pages. A separate warm MCP client made 90 verified three-page copies with
a 3.48 ms median and 4.91 ms p95, excluding independent verification.

## Permanent copies and browser attachments, December 13

Signed local Dev builds only. Disposable files, a temporary headless Chromium
profile, local invoice forms and a synthetic owner draft were used throughout.
No personal site, real submission or public deployment was involved.

With the first candidate, three independent MCP clients raced to save different
packets at one new path, 100 times. Each race produced exactly one winner and
two file_exists conflicts. The first observed bytes before all requests returned
matched the final copy in 100/100 races. A separate reader checked the page
content, rotations and SHA-256. The existing file, source and symlink targets
were unchanged. Winner latency was 4.59 ms median and 6.66 ms p95.

Claude Code, with Front Desk MCP js as its only tool, used two seven-page
manifests with identical basenames and two background invoice forms with
identical titles. It excluded rejected shipments, sorted by carton count,
turned the largest load clockwise, saved two Batch.pdf files in different
folders and reattached both before uploading. Only the archive was reviewed
and saved. The first run took 23.55 s. Independent checks confirmed totals
of 1,255 and 1,068, the two exact file selections, unchanged originals and
neighboring files, one assignment per form, and 142/142 owner characters.
The focus monitor recorded zero activations and no shared panel events.

Tests caught a directory check that treated /var and /private/var as different
locations. The final code checks the actual directory relationship. It also
rejects publishing a staged file if its parent moved, a simulated stop arrived,
or a competing writer got the name during serialization. A whole-file copy
preserves the exact input bytes. The optional ifMatch check is against the
snapshot loaded by this evaluation, not a lock against subsequent edits.

The earlier signed candidate ran for 1,320 seconds with three MCP clients.
Across 4,329 transactions, 435 permanent exports were independently parsed.
Median transaction latency was 102.44 ms (p95 108.91 ms), including form edits
and a PDF operation. The active field received 1,443/1,443 simulated inputs.
There were no blur events, tab switches, focus requests, app activations or
keyboard exceptions in 2,454 samples. The 257 complete footprint readings
with ten Dev processes had first/last twelve-sample medians of 113.1 and
125.8 MiB, peaking at 126.6 MiB. The three workers accounted for 32.5 and
39.5 MiB respectively. All three exited on disconnect before the host restart.
Chromium went from 651.0 to 803.0 MiB separately. This does not establish a
long-term plateau or isolate the cause of growth.

A separate local form reproduced a silent attachment mismatch. Supplying
files as a single string in a transaction returned success but the field
still contained Set 0 (SHA-256 prefix b15169f525ea392f) instead of the requested
Set 1 (018cade554d36640). The harness originally expected the field to clear.
Reading its File bytes established that Chromium retained the old file.

After a signed Dev restart, all 102 files whose hashes were recorded before
restart still matched, as did the page order, contents and rotations of the
435 additional copies. On the updated host the upload test read the intended
Set 1 bytes. It also checked ordered multi-file selection and a parallel
upload. Seven malformed selections were refused without changing the
original receipt or memo. A separate test typed OWNER in the target tab
before a direct upload by ID. It returned user_acting, with zero file changes
and the typed text intact. No desktop input was used.

The updated build also passed the two-manifest Claude trial in 21.40 s,
including 129/129 simulated owner keystrokes, both exact saved and reattached
paths, matching uploaded bytes and no activation or shared panel events.
A further 100 races again had one complete winner each (median 4.61 ms,
p95 5.39 ms). CLI arguments and stdin both saved copies and reported exit
80 on collisions. MCP rejected a changed source and a session-cache output.
The first recovery agent confused the hash option with the output argument.
The request was rejected before code ran. The tool now explains the exact
argument placement on that failure.

After clarifying the MCP schema, a fresh Claude session completed the same
recovery trial with new disposable paths in 24.24 s and ten MCP calls.
It encountered file_changed and file_exists, inspected the existing packet,
saved a byte-identical copy of the smaller packet to a new path and reattached
it. The originals and the occupied destination stayed unchanged. No app
activation, panel or keyboard exception was observed. Both object and encoded
object destinations were separately refused before JavaScript evaluation.

These checks verify local file selection, not acceptance by a remote service.
They do not cover a physical user, network drives, cloud placeholders, native
Save As panels or Preview thumbnail dragging.

## Chrome file selection and partial batches, December 13

A local form restored the previous selection during its change handler.
The two files had identical basenames, lengths and modification times.
The old build reported both steps complete and clicked Save once while the
field still held the first file. Reading the File bytes independently exposed
the mismatch. The first fix stopped the sequence with outcome_unknown,
two total changes (including the initial selection) and zero saves.

With this first build Claude Code used nine Front Desk MCP calls in 22.75 s
to read two seven-page manifests, exclude rejected loads, sort and rotate
pages, save two Batch.pdf copies, reopen them and attach each to the right
background form. Both totals (1,255 and 1,068), individual page contents,
rotations, uploaded bytes, protected siblings, original files, review states
and the single intended save matched. The active tab kept 137/137 simulated
characters with no tab activation, shared panel or keyboard exception.

During 21 minutes on that build, three concurrent MCP clients ran 3,987
transactions. Every transaction read a PDF, selected a file, edited a memo,
changed a checkbox and read the title. Independent checks compared each
selection's SHA-256 and exact change count. All 399 exports retained the
expected text, rotation and hashes across a Dev restart. Median latency
was 132.89 ms and p95 was 142.57 ms. The active tab received 1,329/1,329
simulated characters with no blur, tab activation, focus request, shared
panel, app activation or keyboard exception in 2,345 keyboard samples.

Across 246 complete footprint readings, median memory for the first and last
12 readings was 114.3 and 123.2 MiB (123.9 peak) for ten Dev processes.
Three script workers within that total went from 32.4 to 38.1 MiB and
all three exited on disconnect before restarting the host. Chromium went
from 675.3 to 810.8 MiB (824.2 peak), measured separately. A standalone
worker evaluated 100,000 changing script snippets with simulated form data
in 32.56 seconds, ending at 13.14 MiB. Long-term retention remains open.

The final build snapshots the whole selection and rechecks its identity
after resolving the paths. It verified 80 ordered files with identical names,
sizes and timestamps in 44.8 ms in one trial. A custom button with a hidden
input also worked. Reversed order, a cleared field, a disconnected input
and same-name substitution stopped subsequent writes. A two-tab partial
failure identified the affected tab and left the independent save intact.

In a fresh Claude trial the pending form replaced Batch.pdf with a zeroed
file of identical name, size and timestamp. The other form accepted its
packet. Claude identified the pending tab correctly and did not repeat
the batch (23.93 s, 11 MCP calls). Only the valid tab was reviewed and
saved. Both forms received exactly one change. All 144 simulated owner
keystrokes stayed in the original tab.

In another trial a loopback-only form consumed the file, cleared its picker
and displayed a receipt. Front Desk reported outcome_unknown. Claude
inspected the page and returned the exact receipt without retrying (8.62 s,
three MCP calls, 53/53 simulated owner keystrokes). The local server saw
one POST with the expected SHA-256. Neither run recorded an activation,
shared panel or keyboard exception. These are headless Chromium trials,
not a physical user or a remote site. A verified selection says nothing
about subsequent server acceptance. Immediate consumption still requires
a separate observation of the site's confirmation.

A 110-second repeat with the installed final build completed 348 verified
transactions and 36 exports. Median latency was 133.51 ms and p95 was
141.54 ms. Peak footprint across 21 complete samples was 116.5 MiB for
Dev and 697.9 MiB for Chromium. The owner field retained 116/116 characters,
with zero blur events, focus requests, tab switches, app activations, shared
panels or keyboard exceptions in 207 samples. The full local browser suite
also passed, including the regression that restores the old selection.

## Receipts from auto-upload forms, December 13

A loopback-only invoice form posted the correct PDF once, cleared the picker
and showed its receipt. The previous version stopped with outcome_unknown.
The first implementation accepted a fresh visible prefix alone. A hostile
fixture fooled it twice, including once without sending any request.

The final check requires a trusted input event with the requested backing
paths in order, one matching completed browser write and a new visible
status beginning with the specified success phrase. It accepts a cleared
picker, but refuses a substituted selection or a detached input. A phrase
uses the form's status regions. A selector can narrow the check. Ordinary
uploads still verify selection only. Older extensions without receipt
support cannot start a receipt-dependent batch on the updated host.

Chrome evicted the file request's response body in the first experiment.
The check uses HTTP status and Content-Length, allowing for multipart
overhead. This corroborates the site's message, not its persisted bytes.
Coincidental writes and misleading site content remain possible. A service
worker, a redirect, missing length, a chunked upload, or a receipt that
never changes can leave the action unconfirmed. Do not repeat the upload.

On the first network-aware candidate, Claude Code read the correct new code
from the upload call, entered it in the memo and inspected the form. The
trial took 10.77 seconds and four MCP calls. The local server received exactly
one matching PDF. All 66 simulated owner keystrokes stayed in the active tab.

The same candidate ran 3,681 three-client transactions in 20 minutes.
Each consumed a PDF, uploaded it over loopback, verified a fresh receipt,
edited a memo, toggled a checkbox and read the title. One form used multipart
requests and one delayed every fourth response by 120 ms. The server checked
the exact SHA-256 and request count independently on every round. All 369
exported packets were re-parsed and matched across restart. Median latency
was 136.91 ms and p95 was 231.97 ms. All 1,227 simulated characters stayed
in the owner's draft. No blur, tab activation, focus request, app activation,
shared panel or keyboard exception was observed in 2,231 keyboard samples.

Across 234 complete footprint samples the first and last twelve-sample
medians were 115.4 and 122.8 MiB for ten Dev processes (123.2 peak).
Three workers within that total went from 33.2 to 37.6 MiB. All three exited
on disconnect while the host stayed up. Chromium went from 658.8 to
836.2 MiB (843.6 peak). The cause of browser growth remains unproven.

An adversarial sequence replaced the file control after an uncertain upload.
A subsequent find returned the old ID and stopped before dispatch. A full
state read recovered the correct control. The host now discards stale
handles after effects that may have changed the page. A subsequent lookup
refreshes the tree without reclaiming a tab after user input.

On the installed final build, all 25 disposable cases passed without an
explicit refresh. They included hidden, stale, duplicated and unrelated
receipts, late success, optimistic rollback, changed selection, status 202,
status 422 and a wrong-size request. The 422 case stopped in 34.15 ms
despite a 2,400 ms timeout. In separate trials a simulated person typed in
the target tab while waiting for the response and while waiting for the
receipt to render. The call ended within 16 ms after typing began in each
case. Both retained the person's text and recorded one POST and zero saves.

Claude Code also handled two background invoice tabs with identical stale
receipt codes and different files sharing a basename. It used the phrase
form of the receipt check in a single parallel call. Only the accepted
archive was reviewed and saved. A rejected upload left the pending tab
unchecked and unsaved. The server saw each intended hash exactly once.
Claude identified the fresh code and rejected tab in 18.25 seconds with
four MCP calls. All 110 simulated owner characters remained in the active
tab with no recorded activation, shared panel or keyboard exception.

A 95-second repeat on that build verified 294 transactions, including
30 exports, at 135.45 ms median and 219.49 ms p95. The peak across 18
complete footprint samples was 118.5 MiB for Dev and 701.3 MiB for Chromium.
All 98 simulated characters stayed in the owner tab. No focus requests,
switches, blur events, shared panels, app activations or keyboard exceptions
were observed in 180 keyboard samples. The full local browser suite passed.
These tests used headless Chromium and disposable local sites. Physical
input, external services and long-term browser memory are unqualified.

## Chunked Chrome uploads, December 13

On the previous Dev build a loopback form received all 17 pieces of a
16 MiB + 37 byte file but Front Desk could not confirm it. The new observer
checks contiguous coverage in a single document and endpoint, then requires
a fresh visible receipt. It never retries. The default wait grows with
completed parts, bounded by the call deadline. The first candidate confirmed
a 5.4-second transfer. A failed or ambiguous response still stops the batch.

An isolated Chrome trace showed that a matching upload from another frame
could confirm the wrong form. Binding the observer to the input's frame
rejected that trace for its sibling and accepted it for the correct input.
A separate probe ran 500 assignments twice. After forced garbage collection
the page heap stayed at 776,020 bytes from assignment 100 through 500.
Deliberately holding the remote references raised it to 1,204,436 bytes,
then releasing them brought it to 776,056. This isolates the observer and
does not explain long-running browser footprint growth.

Before the frame and 308 changes, three concurrent MCP clients completed
3,654 transactions in 20 minutes with raw, multipart and chunked uploads.
The server checked every reconstructed digest and counted 20,706 PUTs.
All 366 exported PDFs matched the requested text and rotations and kept
their hashes across a Dev restart. Median latency was 137.11 ms and p95
was 247.89 ms. All 1,218 simulated inputs stayed in the active draft.
No blur, switch, focus request, shared panel, activation or keyboard
exception was recorded in 2,237 keyboard samples.

Across 234 complete samples the first and last twelve-sample medians for
ten Dev processes were 114.8 and 120.0 MiB (122.1 peak). The three workers
went from 33.6 to 39.3 MiB and exited on disconnect while the host stayed
alive. Chrome for Testing went from 690.5 to 945.2 MiB (954.6 peak).
Separate process sampling starting around minute five found 88.6 to 90.0
MiB for the extension and 231.7 to 345.3 MiB for the other renderers.
These are physical footprints. The cause of renderer growth remains open.

On the final signed Dev build, Claude Code used only MCP js to upload two
same-named files in parallel to forms with identical stale receipts. The
server reassembled each file exactly once from 17 pieces. Claude identified
the new code and the rejected tab, reviewed and saved only the accepted
form, and made no memo changes (19.151 seconds, four calls). All 115
simulated keystrokes stayed in the owner's tab. There were no activations,
shared panels or keyboard exceptions in 37 samples.

All 24 range cases passed, including an out-of-order transfer, a 5.19-second
transfer, sequential HTTP 308 acknowledgments with a final 201, and stops
for a sibling frame, missing final success, a wrong acknowledgment, an
overlap hiding a gap, mixed endpoints and an expired explicit wait. Two
simulated interruptions during a chunk response and during receipt rendering
ended the calls within 22 ms of typing. Both retained the typed text and
recorded no save. The 25 earlier receipt cases and local browser suite
passed. The suite clears an earlier selection between independent fixtures.
It also checks that upload paths and query tokens stay out of network output.

The final 105-second run with a shorter interval between rounds completed
1,107 transactions at 121.54 ms median and 220.71 ms p95. Independent
checks matched 111 exported PDFs and 6,273 chunk requests. All 369 simulated
keystrokes stayed in the owner tab. No blur, switch, focus request, activation,
shared panel or keyboard exception was observed in 201 keyboard samples.
Across 21 complete samples Dev peaked at 114.7 MiB and Chrome at 984.9 MiB.

A separate 128 MiB + 37 byte file passed both out-of-order and sequential
acknowledged transfers (129 chunks each, 194 and 251 ms over loopback).
Wrong acknowledgment and missing-piece controls both stopped. On separate
fresh forms a delayed transfer completed in 11.37 s with a 15 s receipt
budget. A 1.2 s budget stopped the next edit even though the server later
completed the transfer. No action was replayed.

All network destinations for file transfers were disposable loopback sites.
The product checks browser metadata and visible feedback. Only the trial
server verifies the bytes independently. Signed-in external sites and physical
typing are unqualified. The download-to-upload trial still uses the harness
to save the download at a known path.

## Handing a Chrome export to another tab, December 13

Previously the test harness saved a Chrome download at a path it supplied
to the agent. The browser trial now keeps that path private and checks the
file independently after the agent attaches it. The extension uses the
downloads permission. Chrome's debugger supplied a GUID and byte count
but no path, and the downloads API used a different integer ID. On two
identically named 87-byte SVGs, the hashes and GUIDs differed. A page
that revoked its blob immediately prevented reading the URL after the click.

The extension looks up an observed URL with at most two results. A
non-unique history match provides no new reference. The host checks the
revision at lookup and before dispatch. The reference is scoped to the
connection and agent session. This does not lock a file against changes
after dispatch or prove that a site stored its bytes.

On the initial candidate, a quiet Claude Code run drew a four-node flow
in an offline copy of Excalidraw, exported one 890 by 100 PNG, found it
through the network log and attached it to a loopback invoice. All three
arrows were bound at both ends. The server received the exact 21,760 bytes
and Claude saved only after a fresh receipt (21.224 seconds, seven calls).
All 120 simulated characters stayed in the owner tab. No activation, panel
or keyboard exception occurred in 41 samples. Some UI fonts fell back
locally. No personal data or signed-in service was used.

A rapid single-tab trial timed out waiting for a download. No uncertain
click was repeated. A fresh profile with a 330 ms interval completed 120
same-name transfers. A separate three-client rehearsal read three of 33
files before completion. The network read now briefly waits on a recent
in-progress transfer. A dedicated export action waits for one observed
download during the click and rejects ambiguity.

Before the single-click shortcut, three independent MCP clients ran for
16 minutes in seven headless tabs. Every agent exported a distinct SVG with
the same name and size, checked its network log, uploaded, confirmed the
receipt, filled a memo and changed a checkbox. The server verified each of
2,976 digests and exact request counts. Median workflow latency was 188.51 ms
and p95 was 280.07 ms. All 992 simulated keystrokes remained in the owner's
field. There were no blur events, focus requests, tab switches, activations,
shared panels or keyboard exceptions in 1,802 samples.

Across 187 complete samples, the first and last twelve-sample medians were
118.3 and 129.5 MiB for ten Dev processes (130.2 peak). Three workers within
that figure went from 35.8 to 39.2 MiB and exited at disconnect with the
host still running. Chrome went from 848.5 to 1,024.1 MiB (1,030.6 peak).
The browser memory increase is unresolved.

On the final signed Dev app the local browser suite passed. A delayed click
produced one verified reference. A separate MCP session could not use it.
Replacing the file with same-length content stopped a parallel batch before
a sibling edit. Two downloads from one click stopped the attachment. When
a simulated person typed during an export, the call yielded in 17 ms,
preserving the text. The source click ran once and the server saw no upload.

Claude's first two-revision run exported twice. Its invoice element ID had
expired when switching tabs, then the label-based attempt returned an
unconfirmed upload. The browser's active tab check failed near teardown.
That trial receives no credit. No uncertain export was repeated.

In a fresh run with the Receipt label and explicit background instructions,
Claude exported a four-node Excalidraw flow, added a second row, exported
again and attached the first version only after both same-name downloads
completed. The final scene contained all eight labels and six arrows bound
at both ends. The server received the exact 21,148-byte first PNG (790 by
100), not the 45,967-byte revision (790 by 300). The receipt matched SHA-256
prefix fde75508f677. Claude saved once (39.481 seconds, 15 calls).

All 233 simulated characters remained in the owner tab. There was no tab
switch, recorded app activation or shared panel. All 75 periodic keyboard
samples passed, but the high-frequency trace showed Front Desk as the system
keyboard target for 31 ms about one second after the last check and save
call began. Cause and impact on physical input remain unproven.

A later shortcut stress trial stopped on an active-tab mismatch after
153 fully checked workflows. No event snapshot was retained at that
assertion. In those first 153 workflows the shortcut median was 160.82 ms
against 177.79 ms for the first 153 full-log workflows. This is a partial
run comparison, not evidence of a sustained speedup. The active-tab failure
and the brief system keyboard observation need separate attribution.

A fresh 66-second diagnostic run with activation logging at the assertion
completed 213 shortcut workflows (157.56 ms median, 250.87 ms p95).
All 71 owner characters arrived. Neither keyboard monitor saw a transfer,
and no tab switch, focus request, panel or activation was recorded. Peak
Dev footprint was 114.8 MiB and Chrome reached 905.3 MiB in 13 complete
samples. A clean repeat does not explain the earlier mismatches.

## Installed Google Chrome and native document handoff, December 13

All browser trials here used Google Chrome 158.0.8127.109 headlessly in
temporary profiles with the Dev native bridge. The websites used their live
frontends. The invoice, order board and refund service were local. The owner
was a separate simulated tab. No signed-in personal profile or physical typing
was tested.

Claude exported two versions of an Excalidraw diagram and uploaded the first
of two same-name PNGs. The bytes were correct but the drawing tab became active
after five owner inputs. Four short repeats did not reproduce the switch.
A separate controlled failure showed that selecting the agent's tab while a
batch waited allowed a subsequent fill to overwrite a draft. Activation now
invalidates the batch and yields until a fresh read. When the awaited text
never appeared, the intermediate fix still took 5.704 s to return a timeout.
Cancelling the wait on control loss returned user_acting in 8 ms in a
matched trial. The installed Chrome suite also verified recovery, profiles,
file transfers, Python and Wikipedia navigation and TodoMVC persistence.

Four Claude sessions on the selection fix passed all 19 checks. The 20-box
Excalidraw diagram had 16 bound arrows, grouped rows, a resized node and a
PNG export. The other sessions edited and filtered TodoMVC tasks, signed and
dragged an order, and attached the right same-name CSV to a refund draft.
The longest took 54.985 s. All 246 owner characters arrived. No switch or
keyboard exception was recorded in 109 samples. Peak measured physical
footprints were 173.4 MiB for Dev and 921.8 MiB for Google Chrome.

Opening the fixture with open -gj left TextEdit active. The edit was refused
and that run stopped. The native runs below started with documents already
open in the background. Cold opening without interruption is still unproven.
A successful TextEdit close initially returned app_not_responding. Front Desk
now rechecks the exact window number and PID after a failed bound post-input
read. It never repeats the input or substitutes another document.

With Dev build 166, Claude read Preview pages 2–4, checked inspection status,
computed -64 reserve cartons from 636, saved a four-row CSV with formulas
and Unicode in TextEdit and attached it in Chrome in 22.571 s. The close
receipt matched the window server, all 160 bytes matched on disk and at the
local endpoint, and there was one save. All 128 owner keystrokes arrived.
A separate 10.192 s Claude run confirmed page four and closed Preview with
one click. The PDF hash was unchanged. Neither run recorded an activation,
keyboard mismatch or shared panel (43 and 20 keyboard samples respectively).

Two deterministic MCP clients then alternated Excalidraw drags and four
TodoMVC checkbox edits while an independent client typed. One run stopped
after 645 rounds on an unexpected active tab. In a fresh instrumented profile,
1,694 rounds completed in 510.09 s. All 3,392 characters arrived without
tab activation or input blur. A separate system keyboard monitor recorded
one 54 ms mismatch without enough information to identify its cause. The
repeat does not establish uninterrupted operation.

Median and p95 batch times were 226/257 ms for drag and Escape, 205/229 ms
for four checkbox changes. Over 101 complete five-second samples, Dev peaked
at 143.8 MiB and Chrome at 1,686 MiB. Median footprints of the first versus
last five samples were 135.9 to 142.7 MiB for Dev and 822.5 to 1,646.9 MiB
for Chrome. One renderer grew from 105 to over 700 MiB. These are physical
footprints, not a measurement of retained JavaScript objects.

A later instrumented run captured an explicit extension request to activate
TodoMVC and focus its window after 201 rounds. The originating gesture is
unknown. Browser tiles previously focused on any mouse-up. Dev build 168
requires a matching press on the same target and cancels it on drag. Twelve
LiveView tests passed. A physical mouse test is still outstanding.

In a separate 303-round run before the tile change, the diagram and checked
tasks survived reload. The page-reported used JS heaps immediately before
and after reload were 36 to 43 MiB for Excalidraw and 8 to 6 MiB for TodoMVC.
Chrome peaked at 985.6 MiB. This does not isolate the cause of renderer growth.
All 611 owner inputs arrived without tab activation or blur. A 59 ms system
keyboard mismatch remains unattributed.

## Existing Chrome profiles and duplicate Mac windows, December 13

A production Sonnet check through the installed 0.2.0 MCP server saw one
Chrome bridge with zero tabs. The running browser had two windows in
another profile. The profile Chrome listed as recently active lacked the
extension. Native window reads and the extension therefore described
different parts of the same running Chrome. No profile was copied, edited
or created for this check. No messages or documents were sent.

On the development build, local setup enumerated the existing profile
directories. Doctor flagged the missing installation without returning
the local account names. The install button was not exercised, because
opening the extensions page would interrupt the owner. A separate protocol
test reproduced a silent extension being reported as an empty list. Tab
reads now report the failure and the browser list shows an unavailable count.

Sonnet read both real Chrome windows through separate Mac handles. It
also distinguished two identically named Superhuman windows. One was
readable, the other returned `needs_front`. Granola exposed a search
button. The earlier production title lookup on Superhuman had returned
`waiting_for_person`. The development run stopped quietly at the blocked
window. No keyboard access was requested. No Slack, Linear or Notion
workspace tab was visible, and their desktop apps were closed. The
Notion toolbar control was an extension, not a workspace.

The first long page cut off the tab strip in the text returned to Sonnet.
Structured element reads still found the missing tabs. After reserving
space for omitted tabs, a fresh Sonnet trial through the signed development
app found every tab ID and label in the text, with one selected per window.
It rechecked the IDs, selection, address controls, extensions buttons,
profile switchers and bookmarks bars. Other page elements were still cut.
There were no app activation events during that agent run. The independent
monitor could not read keyboard ownership continuously.

Forty read-only checks on those two windows agreed with the structured
tab lists. Median 597 ms and p95 642 ms included a separate address and
tab lookup in each window. The sampled development processes peaked at
74 MiB during those checks and 98 MiB during the agent recheck with two
script workers. This excludes Chrome. With one structured read per window
the median was 201 ms across 69 stable observations. Chrome came forward
during that separate run and the selection or control inventory changed.
The trial stopped at the first mismatch. Activation source was unproven.

Earlier isolated Chrome trials reproduced the first-window focus switch
and passed parallel tab creation after the change. A separate public-site
navigation trial still recorded a focus request after navigation. Neither
qualifies signed-in workspace operation. Cold starts of previously
disruptive apps remain unqualified on the owner's desktop.

## Next failures to address

1. Isolate why Preview sometimes keeps the selected thumbnail in place after a drag. Measure residual keyboard transfers during export.
2. Handle sites without a download fallback, native folder selection and disabled Save buttons.
3. Qualify grid selection, formulas, sort, filters and charts on a signed-in test profile.
4. Check whether active worker memory levels off during longer browser workloads.

See the [harness instructions](README.md#concurrent-browser-and-native-document-trials).
