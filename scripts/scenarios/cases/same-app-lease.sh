# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
target_window
id "Stamp Alpha"
stamp=$found
first_session=$CODEX_THREAD_ID
sessions+=("$first_session-other")
CODEX_THREAD_ID=$first_session-other refusal app_in_use app "$target_app"
equals "$target/Alpha.presses" 0
fd click "$stamp"
fd end
CODEX_THREAD_ID=$first_session-other fd app "$target_app"
CODEX_THREAD_ID=$first_session-other id "Stamp Alpha"
CODEX_THREAD_ID=$first_session-other fd click "$found"
within is_value "$target/Alpha.presses" 2
keyboard_is_mine
evidence="second session blocked while leased and could act after owner released"
