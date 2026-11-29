# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start normal sandbox
target_window
stimulus "$target" save
fd state --full
contains "fixture-result"
# The test never sends Return or clicks Save in a remote panel. End exercises window priming.
# A key into a panel another process draws needs the app in front: the person is asked.
refusal waiting_for_person key End
keyboard_is_mine
clipboard_unchanged
equals "$target/Alpha.sheet" ""
need test ! -e "$target/fixture-result.txt"
id "Cancel"
fd click "$found"
within is_value "$target/Alpha.sheet" cancel
keyboard_is_mine
evidence="a key into the sandboxed Save sheet asked the person instead; Cancel by ID closed it, no file written, key holder restored"
