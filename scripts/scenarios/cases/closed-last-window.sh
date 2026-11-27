# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
target_window
stimulus "$target" close-alpha
within is_value "$target/Alpha.visible" false
fd state --full
contains "has no open window"
refusal window_not_open type "must not land"
fd end
fd app "$target_app"
contains "has no open window"
fd key super+n
within is_value "$target/Gamma.visible" true
contains 'Window "Gamma"'
equals "$target/Alpha.text" ""
keyboard_is_mine
evidence="windowless state reachable after Close and end; shortcut created Gamma"
