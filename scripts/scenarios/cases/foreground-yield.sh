# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
target_window
id "Stamp Alpha"
stamp=$found
"$helper" probe "$person_pid" || skip "runner lacks permission to post a fixture-only key probe"
within is_value "$person/keys" 1
( for _ in {1..28}; do "$helper" probe "$person_pid" || exit; sleep 0.4; done ) &
typer=$!
jobs+=("$typer")
refusal user_acting click "$stamp" --with super
kill "$typer" 2>/dev/null || true
wait "$typer" 2>/dev/null || true
jobs=()
equals "$target/Alpha.presses" 0
equals "$target/activations" "$activations"
keyboard_is_mine
clipboard_unchanged
evidence="modifier click did not activate or stamp while the person was typing elsewhere"
