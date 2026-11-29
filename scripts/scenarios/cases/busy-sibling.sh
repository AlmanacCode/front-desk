# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start busy-sibling
target_window
id "Stamp Alpha"
within is_file "$target/sibling-ticks"
before=$(cat "$target/sibling-ticks")
started=$SECONDS
fd click "$found"
elapsed=$((SECONDS - started))
(( $(cat "$target/sibling-ticks") > before )) || fail "Beta did not change during the click"
contains "Confirmed stamp 1"
within is_value "$target/Alpha.presses" 1
equals "$target/Beta.presses" 0
(( elapsed < 4 )) || fail "Alpha waited ${elapsed}s while Beta updated its title"
keyboard_is_mine
evidence="Alpha accepted one background click while Beta kept changing its title"
