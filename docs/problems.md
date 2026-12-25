# Problems

Every failure is one RFC 9457 problem. The CLI prints `error: <detail> [<type>]` and exits with the
status below; `--json` prints the whole problem. Read `type`, never `detail`: the words may
improve, the types are [public API](public-api.md).

| Field | Means |
|---|---|
| `type` | The URI of its row below (`https://github.com/AlmanacCode/front-desk/blob/main/docs/problems.md#<name>`), stable; the CLI prints the name |
| `title` | Fixed per type |
| `detail` | What happened, whether anything ran, and one next step |
| `category` | `invalid`, `unavailable`, `transient`, `needs_auth`, `conflict` or `outcome_unknown` |
| `effect` | Whether the command changed anything: `none`, `applied`, `partial` or `unknown` |
| `context` | Safe fields only (a bundle ID, a batch line number), never app text |
| `instance` | Links the problem to the app's log |

## Exit statuses

| Status | Category | What to do |
|---|---|---|
| 0 | — | Done |
| 64 | `invalid` | Fix the command |
| 69 | `unavailable` | Not available now |
| 75 | `transient` | Run it again |
| 77 | `needs_auth` | The user must act |
| 80 | `conflict` | Read the printed state and decide |
| 81 | (`user_stopped`) | The user stopped you; end the task |
| 82 | `outcome_unknown` | It may have run; check before repeating |

## Types

| Type | Title | Category | Exit |
|---|---|---|---|
| <a id="computer_not_running"></a>`computer_not_running` | Front Desk is not running | `unavailable` | 69 |
| <a id="computer_updating"></a>`computer_updating` | Front Desk is updating | `transient` | 75 |
| <a id="disk_full"></a>`disk_full` | There is not enough disk space | `unavailable` | 69 |
| <a id="version_mismatch"></a>`version_mismatch` | Front Desk needs to restart | `unavailable` | 69 |
| <a id="sandbox_blocked"></a>`sandbox_blocked` | The shell's sandbox blocked the connection | `needs_auth` | 77 |
| <a id="invalid_command"></a>`invalid_command` | The command is not valid | `invalid` | 64 |
| <a id="user_stopped"></a>`user_stopped` | The user stopped you | `needs_auth` | 81 |
| <a id="user_acting"></a>`user_acting` | The user is using the app | `transient` | 75 |
| <a id="app_changed"></a>`app_changed` | The app changed since your last output | `conflict` | 80 |
| <a id="file_changed"></a>`file_changed` | The file has changed | `conflict` | 80 |
| <a id="file_exists"></a>`file_exists` | A file already exists there | `conflict` | 80 |
| <a id="window_in_use"></a>`window_in_use` | Another agent is using the window | `conflict` | 80 |
| <a id="app_protected"></a>`app_protected` | Agents are kept out of the app | `invalid` | 64 |
| <a id="input_blocked"></a>`input_blocked` | Typing is blocked | `needs_auth` | 77 |
| <a id="screen_locked"></a>`screen_locked` | The Mac is locked | `unavailable` | 69 |
| <a id="app_not_found"></a>`app_not_found` | No such app | `invalid` | 64 |
| <a id="app_needs_open"></a>`app_needs_open` | The user needs to open the app once | `needs_auth` | 77 |
| <a id="app_ambiguous"></a>`app_ambiguous` | Several apps have that name | `invalid` | 64 |
| <a id="app_not_chosen"></a>`app_not_chosen` | No app is chosen yet | `invalid` | 64 |
| <a id="app_quit"></a>`app_quit` | The app quit | `unavailable` | 69 |
| <a id="app_not_responding"></a>`app_not_responding` | The app is not responding | `unavailable` | 69 |
| <a id="window_not_open"></a>`window_not_open` | The app has no open window | `unavailable` | 69 |
| <a id="window_not_found"></a>`window_not_found` | No window has that title | `invalid` | 64 |
| <a id="window_not_visible"></a>`window_not_visible` | The window is not visible | `unavailable` | 69 |
| <a id="window_in_stage_manager_strip"></a>`window_in_stage_manager_strip` | The window is in the Stage Manager strip | `needs_auth` | 77 |
| <a id="screenshot_context_missing"></a>`screenshot_context_missing` | A new screenshot is needed | `invalid` | 64 |
| <a id="screenshot_title_redacted"></a>`screenshot_title_redacted` | The window title contains private information | `unavailable` | 69 |
| <a id="needs_front"></a>`needs_front` | The app must be in front | `needs_auth` | 77 |
| <a id="element_gone"></a>`element_gone` | The element no longer exists | `conflict` | 80 |
| <a id="element_covered"></a>`element_covered` | A sheet or dialog covers the element | `conflict` | 80 |
| <a id="element_unknown"></a>`element_unknown` | No element has that ID | `invalid` | 64 |
| <a id="element_not_settable"></a>`element_not_settable` | The element cannot take a value | `invalid` | 64 |
| <a id="action_not_found"></a>`action_not_found` | The element has no such action | `invalid` | 64 |
| <a id="text_not_found"></a>`text_not_found` | The text is not in the element | `invalid` | 64 |
| <a id="menu_not_found"></a>`menu_not_found` | No menu item has that path | `invalid` | 64 |
| <a id="setup_in_progress"></a>`setup_in_progress` | Front Desk setup is incomplete | `transient` | 75 |
| <a id="setup_declined"></a>`setup_declined` | The user chose not to set up Front Desk | `needs_auth` | 77 |
| <a id="screen_access_off"></a>`screen_access_off` | Screen access is off | `needs_auth` | 77 |
| <a id="screenshot_stale"></a>`screenshot_stale` | The screenshot needs refreshing | `conflict` | 80 |
| <a id="permission_missing"></a>`permission_missing` | A switch was turned off | `needs_auth` | 77 |
| <a id="wrong_location"></a>`wrong_location` | Front Desk is not in Applications | `needs_auth` | 77 |
| <a id="another_copy_running"></a>`another_copy_running` | Another copy of Front Desk is running | `needs_auth` | 77 |
| <a id="keyboard_returned"></a>`keyboard_returned` | The user's keyboard was given back | `outcome_unknown` | 82 |
| <a id="waiting_for_person"></a>`waiting_for_person` | The person has been asked | `transient` | 75 |
| <a id="declined_by_person"></a>`declined_by_person` | The person said not now | `needs_auth` | 77 |
| <a id="ask_expired"></a>`ask_expired` | The ask ended unanswered | `unavailable` | 69 |
| <a id="deadline_reached"></a>`deadline_reached` | The shell's time limit came first | `transient` | 75 |
| <a id="script_error"></a>`script_error` | Your code threw an error | `invalid` | 64 |
| <a id="script_reset"></a>`script_reset` | Your code was ended | `invalid` | 64 |
| <a id="outcome_unknown"></a>`outcome_unknown` | The command may have run | `outcome_unknown` | 82 |
| <a id="internal_error"></a>`internal_error` | Front Desk hit an internal error | `outcome_unknown`, or `unavailable` when nothing ran | 82 or 69 |

An action whose effect nothing in the window shows yet is not a Problem: it exits 0 with the state
and a note, `No visible change yet after …`, and a batch goes on. `outcome_unknown` is kept for an
input that may not have been delivered: Front Desk or the app stopped responding while it was sent.

`window_in_use` names the other agent and, for a window conflict, the window. Choose another
window or wait for its owner to finish. App menus and application shortcuts need exclusive use
of the app while the command runs.

## Asks

A step only the person can do opens an ask instead of failing for good: an input that works only
with its app in front, text into a password field, or `computer ask`. The person sees it on the
agent's live-view tile and in the menu, never with their keyboard taken. The command ends with
`waiting_for_person`, nothing ran, and `context` carries `ask` (its ID), `reason` and `waited_s`.

When the person has not touched the Mac for two minutes, or its screen is locked, the detail says
so and tells the agent not to wait on the ask now (`context.person` is `away` with `idle_s`, or
`locked`). The ask stays open for their return.

`computer wait [ASK] [--for DURATION]` waits for the answer within the shell's time limit (or
`--for`), without holding the session, so the agent's other commands still run. It exits 0 once the
person is done, printing how and then what changed in the ask's window; 75 while they have not
finished; 77 `declined_by_person` after Not now; 69 `ask_expired` when nobody answered within an
hour, the agent stopped waiting for two minutes, or Front Desk restarted. Running the original
command again joins the open ask instead of asking twice.

When the person uses the very window an agent holds, the agent's input waits and the tile asks
them (reason `your-window`): **Carry on** gives the window back (its window-local input runs again
while they look; keys and menus still wait for them to leave the app; their next input there takes
it back), **Keep it** ends the agent's hold, so its wait ends with `declined_by_person` and later
inputs on that window with `window_in_use`. Leaving the window for 3 seconds ends the ask.

While the person handles a `sign-in` or `payment` ask, every read and screenshot of that window
waits (`waiting_for_person` for the asking agent, `user_acting` for others), and the tile shows no
picture of it. Done is read from the window server and the activity tap (the window closed or its
title changed, the person used it and then went back to other work for 3 seconds, or they pressed
Done) and, once secure input is off and they have been quiet for 2 seconds, from whether the
element the ask names is gone.
