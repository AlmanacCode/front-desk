# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
stimulus "$target" hide
within is_value "$target/hidden" true
target_window
id "Stamp Alpha"
fd click "$found"
within is_value "$target/Alpha.presses" 1
refusal window_not_visible type "never unhide"
equals "$target/Alpha.text" ""
equals "$target/hidden" true
keyboard_is_mine
evidence="hidden AX click landed, typing refused, app stayed hidden"
