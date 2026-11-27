# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
stimulus "$target" minimize
within is_value "$target/Alpha.minimized" true
target_window
id "Stamp Alpha"
fd click "$found"
within is_value "$target/Alpha.presses" 1
refusal window_not_visible key End
equals "$target/Alpha.minimized" true
equals "$target/keys" 0
keyboard_is_mine
evidence="minimized AX click landed with zero keys and no restore"
