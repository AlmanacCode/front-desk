# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
stimulus "$target" tab
target_window Beta
id "Stamp Beta"
fd click "$found"
within is_value "$target/Beta.presses" 1
equals "$target/Alpha.presses" 0
keyboard_is_mine
evidence="tab Beta alone received input while both tabs shared one application"
