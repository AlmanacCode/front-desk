# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
target_window
stimulus "$target" popover
fd state --full
contains "Scenario Date"
fd key Escape
fd state --full
need test "$(element 'Scenario Date')" = ""
equals "$target/Alpha.presses" 0
keyboard_is_mine
evidence="popover date control appeared and dismissed without activating its owner"
