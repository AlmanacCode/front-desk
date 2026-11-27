# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
target_window
id "Stamp Alpha"
stamp=$found
kill -STOP "$target_pid"
start_time=$SECONDS
refusal 'app_not_responding|deadline_reached|outcome_unknown|internal_error' click "$stamp"
elapsed=$((SECONDS - start_time))
(( elapsed <= 40 )) || fail "hung AX blocked for ${elapsed}s"
# Kill while stopped so queued events cannot be delivered on resume.
kill -KILL "$target_pid"
equals "$target/Alpha.presses" 0
fd app "$person_app"
contains 'Window "Alpha"'
keyboard_is_mine
evidence="hung fixture refused in ${elapsed}s; another app was readable"
