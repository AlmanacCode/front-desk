# Agent desk (experiment)

The agent desk keeps agents' windows off the person's screens. While an agent works, Front Desk
holds a virtual display that only software can see. Windows the agent opens go there instead of
over the person's work, and the live view tile lets the person watch them.

This is a development-build experiment. It is off unless turned on, release builds do not contain
it, and nothing about it is public API.

```sh
defaults write com.usealmanac.computeruse.dev AgentDesk -bool true   # then restart Front Desk Dev
defaults delete com.usealmanac.computeruse.dev AgentDesk             # off again
```

## What it does

- **One display, parked at a corner.** The first input an agent sends makes the desk display:
  1440 × 900 points, twice the pixels where macOS allows. It stands to the right of the person's
  displays, above the top of the rightmost one. It touches their screens at one corner only, so the
  person's pointer cannot slide onto it along an edge. Its own process (`Contents/Helpers/agent-desk`)
  holds it. That process checks the person's arrangement before and after every step: positions,
  mirroring and which display is main. If anything of theirs changes, it lets the display go at
  once. Then the desk makes no new display for 30 minutes.
- **New windows are caught.** Before an agent's input reaches an app, the desk watches that app's
  new windows through Accessibility. A window that appears within 3 s of the agent's input is moved
  onto the desk, unless the person used the app since. All windows of an app an agent opened in
  the last 30 s are moved too. Every other window stays where it opened.
- **The agents' own browser.** An agent that names Google Chrome gets a second Chrome process. It
  has its own profile and is never the person's. It starts with no window. Each window opens
  through Chrome's developer tools, in the background, at the desk's frame, so it never comes in
  front. The person's Chrome keeps its key window and its signed-in sessions.
- **Stage Manager.** A second app on one display pushes the first into that display's strip. There
  only Accessibility reaches it. So with Stage Manager on, each app the agent works in gets a desk
  display of its own, at most three. After that, the app used longest ago shares.
- **The live view.** A window on the desk is out of the person's sight, so the live view shows its
  tile, live, as it does for a covered or minimised window.
- **Letting go.** When no agent has worked for two minutes, the agents' browser quits. The desk
  goes once nothing the agents opened is left on it. When Front Desk quits, the browser closes and
  windows left on the desk are minimised before the display goes, so none lands over the person's
  work. If Front Desk crashes, the holder sees its input close and exits. macOS then moves the
  desk's windows onto the main display; nothing is lost.

## Limits

- The display classes are not public API. They are looked up at run time, and each selector is
  checked before use. A macOS without them gets no desk; it does not crash.
- macOS learns of a new window before Accessibility reports it. A window can therefore show on the
  person's screen for a few hundred milliseconds before it moves. With Stage Manager on, it shows
  in their strip, not on their stage.
- "Displays have separate Spaces" must be on. Without it, a desktop switch would take the desk's
  windows away, so the desk stays off.
- Every display identity macOS sees leaves a colour profile and a ColorSync record, as a monitor
  does. The desk reuses three fixed identities: vendor `0x1A2B`, product `0x0F0D`, serials 1–3.
  Removing those records needs an administrator.
- The agents' browser profile starts signed out. Front Desk opens its windows over a connection
  inherited by that Chrome process at launch. macOS can show two Chrome icons in the Dock while
  both browser processes are running.
- A screen lock stops input on every display, the desk's included.

The design follows the published notes of [Agent Screen](https://github.com/Fanzzzd/agent-screen)
(MIT), which gives each agent session a virtual display. Its rules on who owns a new window, on
display identities and on agents' browser instances apply here too. No code is taken from it.
