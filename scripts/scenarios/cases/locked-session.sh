# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
target_window
id "Stamp Alpha"
stamp=$found
[[ ${FD_SCENARIO_ASSISTED:-0} == 1 && -t 0 ]] || skip "requires a verifier at the console"
restore_instruction="unlock the disposable Mac locally"
printf '%s\n' "Lock this test Mac now. Wait until the test prints evidence before you unlock." >&2
test_session_locked() { [[ $("$helper" session-state) == locked ]]; }
within test_session_locked
refusal screen_locked click "$stamp"
equals "$target/Alpha.presses" 0
prompt_for "Lock verified. Unlock locally and leave the fixture windows in place."
restore_instruction=""
fd app "$target_app"
id "Stamp Alpha"
fd click "$found"
within is_value "$target/Alpha.presses" 1
evidence="locked session refused before input; after local unlock fresh input succeeded"
