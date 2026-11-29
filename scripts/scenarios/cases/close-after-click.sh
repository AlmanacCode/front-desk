# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start two
target_window
id "Stamp Alpha"
stimulus "$target" close-after-stamp
fd click "$found"
contains 'Window "Beta"'
within is_value "$target/Alpha.presses" 1
equals "$target/Beta.presses" 0
keyboard_is_mine
evidence="One click closed Alpha and returned the surviving Beta window"
