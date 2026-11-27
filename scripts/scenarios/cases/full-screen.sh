# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
stimulus "$target" focus
stimulus "$target" full-screen
within is_value "$target/Alpha.full-screen" true
stimulus "$person" focus
within focus_is "$person_pid"
target_window
id "Stamp Alpha"
fd click "$found"
within is_value "$target/Alpha.presses" 1
equals "$target/Alpha.full-screen" true
keyboard_is_mine
evidence="full-screen document stayed full-screen and received precisely one action"
