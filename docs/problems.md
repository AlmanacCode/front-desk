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

A background drag can return `outcome_unknown` after posting its mouse events. On an inactive macOS window, a view can consume the first mouse-down without starting a drag. Both a missed drag and a completed drag can produce this reply. Check the destination before repeating the gesture.

## Types

| Type | Title | Category | Exit |
|---|---|---|---|
| <a id="computer_not_running"></a>`computer_not_running` | Front Desk is not running | `unavailable` | 69 |
| <a id="version_mismatch"></a>`version_mismatch` | Front Desk needs to restart | `unavailable` | 69 |
| <a id="sandbox_blocked"></a>`sandbox_blocked` | The shell's sandbox blocked the connection | `needs_auth` | 77 |
| <a id="invalid_command"></a>`invalid_command` | The command is not valid | `invalid` | 64 |
| <a id="user_stopped"></a>`user_stopped` | The user stopped you | `needs_auth` | 81 |
| <a id="user_acting"></a>`user_acting` | The user is using the app | `transient` | 75 |
| <a id="app_changed"></a>`app_changed` | The app changed since your last output | `conflict` | 80 |
| <a id="app_in_use"></a>`app_in_use` | Another agent is using the app | `transient` | 75 |
| <a id="app_protected"></a>`app_protected` | Agents are kept out of the app | `invalid` | 64 |
| <a id="input_blocked"></a>`input_blocked` | Typing is blocked | `needs_auth` | 77 |
| <a id="screen_locked"></a>`screen_locked` | The Mac is locked | `unavailable` | 69 |
| <a id="app_not_found"></a>`app_not_found` | No such app | `invalid` | 64 |
| <a id="app_ambiguous"></a>`app_ambiguous` | Several apps have that name | `invalid` | 64 |
| <a id="app_not_chosen"></a>`app_not_chosen` | No app is chosen yet | `invalid` | 64 |
| <a id="app_quit"></a>`app_quit` | The app quit | `unavailable` | 69 |
| <a id="app_not_responding"></a>`app_not_responding` | The app is not responding | `unavailable` | 69 |
| <a id="window_not_open"></a>`window_not_open` | The app has no open window | `unavailable` | 69 |
| <a id="window_not_found"></a>`window_not_found` | No window has that title | `invalid` | 64 |
| <a id="window_not_visible"></a>`window_not_visible` | The window is not visible | `unavailable` | 69 |
| <a id="background_drag_unavailable"></a>`background_drag_unavailable` | Background dragging is unavailable | `unavailable` | 69 |
| <a id="needs_front"></a>`needs_front` | The app must be in front | `needs_auth` | 77 |
| <a id="element_gone"></a>`element_gone` | The element no longer exists | `conflict` | 80 |
| <a id="element_covered"></a>`element_covered` | A sheet covers the element | `conflict` | 80 |
| <a id="element_unknown"></a>`element_unknown` | No element has that ID | `invalid` | 64 |
| <a id="element_not_settable"></a>`element_not_settable` | The element cannot take a value | `invalid` | 64 |
| <a id="action_not_found"></a>`action_not_found` | The element has no such action | `invalid` | 64 |
| <a id="text_not_found"></a>`text_not_found` | The text is not in the element | `invalid` | 64 |
| <a id="menu_not_found"></a>`menu_not_found` | No menu item has that path | `invalid` | 64 |
| <a id="setup_in_progress"></a>`setup_in_progress` | Front Desk setup is incomplete | `transient` | 75 |
| <a id="setup_declined"></a>`setup_declined` | The user chose not to set up Front Desk | `needs_auth` | 77 |
| <a id="screen_access_off"></a>`screen_access_off` | Screen access is off | `needs_auth` | 77 |
| <a id="permission_missing"></a>`permission_missing` | A switch was turned off | `needs_auth` | 77 |
| <a id="keyboard_returned"></a>`keyboard_returned` | The user's keyboard was given back | `outcome_unknown` | 82 |
| <a id="deadline_reached"></a>`deadline_reached` | The shell's time limit came first | `transient` | 75 |
| <a id="script_error"></a>`script_error` | Your code threw an error | `invalid` | 64 |
| <a id="script_reset"></a>`script_reset` | Your code was ended | `invalid` | 64 |
| <a id="outcome_unknown"></a>`outcome_unknown` | The command may have run | `outcome_unknown` | 82 |
| <a id="internal_error"></a>`internal_error` | Front Desk hit an internal error | `outcome_unknown`, or `unavailable` when nothing ran | 82 or 69 |
