# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
stimulus "$target" offscreen
within fixture_window_is_on_screen false
target_window
id "Stamp Alpha"
fd click "$found"
within is_value "$target/Alpha.presses" 1
within fixture_window_is_on_screen false
keyboard_is_mine
evidence="off-display fixture remained off-screen and got exactly one AX action"
