# Changelog

Every change a user or an agent can notice, newest first. The format is
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions follow
[Semantic Versioning](https://semver.org) as described in [docs/public-api.md](docs/public-api.md).

## [Unreleased]

### Added

- Another app can carry Front Desk in its `Contents/Helpers` under its own name. The carried copy counts as installed when that app is in Applications, uses its own name in menus, reports and errors, restarts into a new version once agents are idle, and stays in place when someone removes it. It leaves onboarding to that app: no setup window or card, no files for agents, and screenshots work as soon as Screen Recording is on. `scripts/build-app --almanac` builds Almanac Computer Use this way.
- Two problem types, both exit 77: `wrong_location` when the app is outside Applications, and `another_copy_running` when a different copy is answering. Both used to be `permission_missing`, which now always means Accessibility is off.

### Fixed

- Front Desk no longer hangs when it reopens itself after a macOS switch changes. It could stop answering agents until it was force quit.

## [0.4.1] - 2026-12-25

### Fixed

- Agents can use apps again after a break. Once an agent had finished with its apps, the same conversation after 30 minutes, or a new one under the same name days later, could be refused every window until Front Desk was restarted. An agent that came back right after `computer end` could be refused too.

## [0.4.0] - 2026-12-13

### Updating

- Reload Front Desk in each Chrome profile and refresh the tabs you want to use. Restart connected agent sessions for the new browser commands. Run `computer browsers` to check profile IDs.
- This release includes the browser gestures, screenshots and memory improvements listed under 0.3.0.

### Highlights

- Keep browser actions tied to the tab and profile you chose, even when two profiles have the same name. Pass a row from `computer.tabs()` to `computer.tab(row)` to reuse the open page.
- Read native tabs in a Chrome window with `app.tabStrip()` when the extension is unavailable. Page widgets stay out of the list.
- Verify downloads and file selections before continuing a browser task. Background batches yield when you select the tab.
- Read and rearrange saved PDF pages and export a new copy without overwriting the original.

### Known limits

- Without the extension, opening a new Chrome tab can still require Chrome in front. Some native drags and save dialogs still need foreground access.

### Changed

- A JavaScript handle selected by document title stays on that window when another document in the same app is selected. Use `app.window(title)` to change the target explicitly. Element IDs from sibling documents are rejected.
- Native file menu commands and common dialog shortcuts now yield during typing. Quiet sessions get alternatives for blocked steps without routine requests for help.

### Added

- Native controls accept decimal element IDs captured as strings. Keyboard methods still require numeric IDs.
- `computer doctor` reports confirmed background panel transfers since launch, including the latest and longest duration.

### Fixed

- A new agent can take a window as soon as the previous owner exits and its call finishes, without waiting for periodic cleanup.

## [0.3.0] - 2026-12-12

### Updating

- Reload Front Desk on the extensions page in each connected browser profile after updating the Mac app. Refresh tabs already in use. Click the extension to name a profile. Agents can use `computer browsers` to find the current IDs. Replace any saved profile selectors with the exact IDs shown.
- Restart connected agent sessions to pick up the updated tool descriptions.

### Added

- Agents can draw multi-point paths, hold before dragging, use modifiers, hover, scroll sideways and drop items in browser tabs.
- MCP agents can see browser screenshots directly and request just the part of a page they need. Mini players stay separate from those screenshots.

### Changed

- Mac controls can respond as soon as they are ready. Browser actions show changed controls by default. Request full state for a fresh view.
- The browser extension identifies its own profile. Ambiguous and disconnected targets are refused. A click, key or scroll in a controlled tab can interrupt a batch.
- Reduced memory use in long-running JavaScript sessions. Private MCP workers are released when their clients disconnect.
- Remote file picker menus now use the same keyboard protection whether clicked directly or opened by a menu command.

### Known limits

- Opening a Mac document or a Save sheet can still take focus. Stage Manager can prevent pixel gestures on a thumbnail. Some exports and folder selections require the app in front.

## [0.2.0]

### Added

- **Background Chrome browser layer:** zero-flag multi-profile Chrome automation with extension-backed profile detection, atomic semantic transactions (`computer.run`), concurrent background tabs (`computer.parallel`), heredoc batching, and full JS/MCP parity (`tab.find()`, deadline propagation, and timeout reporting).
- **FocusShield:** proactive focus protection returns your app immediately when an agent action causes Chrome or another app to steal focus, while keeping your clipboard, held keys, and drags isolated from agent input.
- **Shadow Display & Electron AX hydration:** optional hidden virtual display (`CGVirtualDisplay`) for background Electron/Chromium apps with automatic accessibility hydration.
- **On-device OCR, local JIT skills & opt-in Jev:** built-in Vision OCR (`ocr`, `clickText`), reusable local skills (`computer.skill.save/run/list`), and strictly opt-in System-1 Jev (`computer jev enable`).
- **Polished onboarding, Settings & Cursor support:** streamlined setup flow, minimal Settings UI with a real `Open at login` toggle, automatic skill updates on app upgrade, and Cursor auto-discovery alongside Claude Code, Codex, and Gemini.
- **Ask loop & app guides:** agents ask you when a step genuinely needs your input instead of failing blindly; added built-in guides for Chrome, Slack, Notion, Preview, Finder, Music, Spotify, Calendar, Clock, and Numbers.

### Changed

- **Breaking agent API change:** `window_in_use` (exit 80) replaces `app_in_use`. Agents can work in different windows of the same app simultaneously.
- Opening an app for an agent no longer takes your front app away, even for a moment. Front Desk opens apps behind yours itself, and asks you before opening apps that force themselves forward (such as Chromium apps).
- An app that quits or crashes now answers `app_quit` with how to open it again. Blocking dialogs (alerts, Open panels) become the app's state and refuse input to covered windows with `element_covered`.
- The display stays awake while an agent works (`computer doctor` reports keep-awake status).
- Apps in your own Applications folder can be opened by name while not running; `app` waits up to 4 s for the first window.
- Commands re-read changed windows once and proceed unless your changes conflict; `app_changed` now reports only real clashes.
- Removed hardcoded terminal, editor, and agent-app blocks from `ProtectedApps` (customizable in Settings).
- Stale element IDs from before a Front Desk restart are refused with instructions to re-read.
- Supported Chrome toolbar dropdowns open on the first click in a background window.

## [0.1.1]

- Improved first-run setup. Front Desk works in limited mode without Screen Recording.
- Background clicks open Slack channels, supported web rows, and Chrome page menus. Double-click
  rows that open only on a double-click.
- Front Desk now reports an unknown outcome when it cannot see a change after clicking web content.
- Front Desk recognizes when you take over an app while Secure Input is active.
- The agent cursor and mini-player stay with the agent while it works, including between actions.
- Some Chrome page menus still need the browser in front, including toolbar dropdowns that
  Chrome exposes as empty groups when closed.

## [0.1.0] - Unreleased

The first release.

### Added

- `computer`: pick an app (`app`, `apps`, `window`), read it (`state`, `find`, `screenshot`) and
  act on it (`click`, `set`, `type`, `paste`, `key`, `scroll`, `drag`, `select`, `action`, `menu`),
  one command at a time or several per call. Every action prints what changed.
- Element IDs that never repeat within a conversation, and diffs against the agent's last output.
- Code mode: `computer js` runs JavaScript on the same commands, with variables kept for the
  conversation, in a sandboxed process.
- Agents work in the background: clicks and keys reach the app without moving the pointer or
  bringing the app forward. Front Desk never brings an app forward or switches your desktop: an
  input only the front takes is refused (`needs_front`), and the agent asks you.
- Agents wait while you use the app they want, and look again before acting.
- Stop: ⌃⌘⎋, the menu or the live view stops every agent, and the Stop holds until the agent goes
  quiet.
- Keep agents out of: terminals, agent apps, Front Desk and macOS security dialogs always;
  password managers, System Settings and iPhone Mirroring by default; any app you add.
- Setup: two switches, a practice run, and every agent found connected (skill and the `computer`
  command), with nothing to type. A card when an agent asks before setup, and a Fix card if macOS
  turns a switch off.
- The agent cursor with the agent's name tag, the menu bar name tag (idle, working, needs you),
  Recently, and a live view of agents working in windows you can't see.
- Settings, and Remove Front Desk…, which takes away everything the app wrote.
- Signed automatic updates, installed only while no agent is working.

[Unreleased]: https://github.com/AlmanacCode/front-desk/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/AlmanacCode/front-desk/releases/tag/v0.2.0
[0.1.1]: https://github.com/AlmanacCode/front-desk/releases/tag/v0.1.1
[0.1.0]: https://github.com/AlmanacCode/front-desk/releases/tag/v0.1.0
