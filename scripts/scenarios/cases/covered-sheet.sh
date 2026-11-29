# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

# The button publishes its count so the click can be confirmed after the sheet closes.
start click-benchmark
target_window
id "Stamp Alpha"
old=$found
stimulus "$target" sheet
fd state --full
contains "Scenario Confirmation"
refusal element_covered click "$old"
equals "$target/Alpha.presses" 0
id "Cancel Sample"
fd click "$found"
within is_value "$target/Alpha.sheet" cancel
id "Stamp Alpha"
fd click "$found"
within is_value "$target/Alpha.presses" 1
contains "Confirmed stamp 1"
equals "$target/Beta.presses" 0
keyboard_is_mine
evidence="covered button refused; Cancel hit the sheet, then owner worked"
