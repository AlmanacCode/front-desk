# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
other_app="$work/Other Fixture.app"
bundle "$other_app" "Other Fixture" other
launch "$other_app" "$work/other" normal
target_window
id "Stamp Alpha"
first_id=$found
first_session=$CODEX_THREAD_ID
sessions+=("$first_session-other")
CODEX_THREAD_ID=$first_session-other fd app "$other_app"
CODEX_THREAD_ID=$first_session-other id "Stamp Alpha"
other_id=$found
"$bin" click "$first_id" >"$work/first.out" 2>"$work/first.err" &
first_job=$!
jobs+=("$first_job")
CODEX_THREAD_ID=$first_session-other fd click "$other_id"
wait "$first_job" || fail "first agent did not finish"
jobs=()
within is_value "$target/Alpha.presses" 1
within is_value "$work/other/Alpha.presses" 1
keyboard_is_mine
evidence="parallel clicks with separate sessions landed once in each app"
