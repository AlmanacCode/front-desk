# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start swiftui
target_window
touch "$target/open-sibling"
id "Scenario SwiftUI Toggle"
fd click "$found"
contains 'Window "Gamma"'
within is_value "$target/swiftui-selected" true
within is_file "$target/Gamma.window"
equals "$target/swiftui-presses" 1
equals "$target/swiftui-front" "$person_pid"
keyboard_is_mine
evidence="The background button ran once and Front Desk returned its new Gamma window"
