# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
target_window
fd menu "Scenario > New Sample"
within is_value "$target/Gamma.visible" true
contains 'Window "Gamma"'
equals "$target/Alpha.presses" 0
keyboard_is_mine
evidence="native menu ran once and the resulting window was reported"
