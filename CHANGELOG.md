# Changelog

Every change a user or an agent can notice, newest first. The format is
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions follow
[Semantic Versioning](https://semver.org) as described in [docs/public-api.md](docs/public-api.md).

## [Unreleased]

- `computer open <url>` opens a web page for an agent in a new window of your own Chrome, signed in
  as you are, without taking your front app: Front Desk's Chrome extension makes the window with
  Chrome's "don't focus" flag, and your app stays in front (with Stage Manager on, the window waits
  in the strip). Add the extension once from `Front Desk.app/Contents/Resources/chrome-extension`
  (see the README). Without it the command answers the new problem type
  `browser_extension_missing`.

- When an app comes to the front because of an agent (Chrome opening a tab, an app another app
  started on the agent's click), your app is put back at once instead of a second or two later. A
  click or key press of yours just before always wins.

- Opening an app for an agent no longer takes your front app away, even for a moment. Front Desk
  opens apps behind yours itself, and does not open an app that brings itself to the front when it
  opens (apps built on Chromium, such as Slack and Chrome, or an app it saw do so): the agent asks
  you to open it.
- An app that quits or crashes now answers `app_quit` with how to open it again. Before, its
  state said it had no window open and suggested File > New.
- A dialog that blocks its app (an alert, an Open panel) is now the app's state, even when it
  opened between commands. Input to the app's other windows is refused with `element_covered`
  until the dialog is answered, instead of ending with an unknown outcome.
- The display stays on while an agent works in an app, so an unattended Mac no longer locks
  part way through a task. `computer doctor` says whether it is being kept on.
- Apps in your own Applications folder can be opened by name while they are not running.
- `app` waits up to 4 s for the first window of an app it just opened, and says the app is still
  opening instead of suggesting File > New when none has appeared yet.
- An element ID from before Front Desk restarted is refused with how to read the app again.
- Supported Chrome toolbar dropdowns open on the first click in a background window.
- A command no longer stops just because you or the app changed the window after the agent last
  looked, or because the agent paused. It reads the window once and runs when the change is not
  in its way. Its output first says what changed and whether you did it, so new messages or your
  typing are not taken for the agent's work.
- `app_changed` now means a real clash: you typed in the field the agent writes to (your text is
  kept), changed the element it named, moved the keyboard focus, opened another page or document,
  or the window changed under a point from its screenshot. The error says which.
- Breaking agent API change for the next minor release. `window_in_use` (exit 80) replaces
  `app_in_use`. Agents can use different windows in the same app.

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

[Unreleased]: https://github.com/AlmanacCode/front-desk/compare/v0.1.1...HEAD
[0.1.1]: https://github.com/AlmanacCode/front-desk/releases/tag/v0.1.1
[0.1.0]: https://github.com/AlmanacCode/front-desk/releases/tag/v0.1.0
