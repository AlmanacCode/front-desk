# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start two
target_window
id "Stamp Alpha"
stamp=$found
first_session=$CODEX_THREAD_ID
sessions+=("$first_session-other")
CODEX_THREAD_ID=$first_session-other fd app "$target_app"
CODEX_THREAD_ID=$first_session-other fd window Beta
CODEX_THREAD_ID=$first_session-other id "Stamp Beta"
beta=$found
CODEX_THREAD_ID=$first_session-other refusal window_in_use window Alpha
equals "$target/Alpha.presses" 0
"$bin" click "$stamp" >"$work/first.out" 2>"$work/first.err" &
first_job=$!
jobs+=("$first_job")
CODEX_THREAD_ID=$first_session-other fd click "$beta"
wait "$first_job" || fail "first agent did not finish"
jobs=()
within is_value "$target/Alpha.presses" 1
within is_value "$target/Beta.presses" 1
CODEX_THREAD_ID=$first_session-other refusal window_in_use key super+w
equals "$target/Alpha.visible" true
equals "$target/Beta.visible" true
fd end
CODEX_THREAD_ID=$first_session-other fd window Alpha
CODEX_THREAD_ID=$first_session-other id "Stamp Alpha"
CODEX_THREAD_ID=$first_session-other fd click "$found"
within is_value "$target/Alpha.presses" 2
equals "$target/Beta.presses" 1
keyboard_is_mine
evidence="parallel sessions hit separate windows; the second session could act in Alpha after release"
