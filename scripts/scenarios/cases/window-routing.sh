# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start two
stimulus "$target" focus-beta
stimulus "$person" focus
within focus_is "$person_pid"
target_window Alpha
id "Stamp Alpha"
old=$found
fd click "$old"
contains 'Window "Alpha"'
within is_value "$target/Alpha.presses" 1
equals "$target/Beta.presses" 0
stimulus "$target" close-alpha
within is_value "$target/Alpha.visible" false
fd state --full
contains 'Window "Beta"'
refusal 'element_gone|window_not_open' click "$old"
equals "$target/Beta.presses" 0
id "Stamp Beta"
fd click "$found"
within is_value "$target/Beta.presses" 1
keyboard_is_mine
evidence="Alpha edited and reported, closed Alpha ID refused, Beta works on fresh read"
