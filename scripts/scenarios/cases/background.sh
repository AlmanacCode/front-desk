# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
target_window
id "Stamp Alpha"
fd click "$found"
within is_value "$target/Alpha.presses" 1
contains 'Window "Alpha"'
fd type "background sample"
within is_value "$target/Alpha.text" "background sample"
equals "$person/Alpha.text" ""
keyboard_is_mine
clipboard_unchanged
need test "$("$helper" where)" = "$pointer"
equals "$target/activations" "$activations"
evidence="one stamp and exact text in Alpha, front/key focus PID $person_pid, pointer and clipboard unchanged"
