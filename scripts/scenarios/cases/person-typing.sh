# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
target_window
id "Stamp Alpha"
stamp=$found
"$helper" probe "$target_pid" || skip "runner lacks permission to post a fixture-only key probe"
within is_value "$target/keys" 1
refusal app_changed click "$stamp"
equals "$target/Alpha.presses" 0
id "Stamp Alpha"
fd click "$found"
within is_value "$target/Alpha.presses" 1
keyboard_is_mine
evidence="a person key made the next click stale; fresh read led to exactly one stamp"
