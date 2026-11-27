# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start swiftui
target_window
id "Scenario SwiftUI Toggle"
fd click "$found"
within is_value "$target/swiftui-selected" true
fd state --full
contains "Scenario SwiftUI Selected"
id "Scenario SwiftUI Toggle"
fd click "$found"
within is_value "$target/swiftui-selected" false
fd state --full
need test -z "$(element 'Scenario SwiftUI Selected')"
keyboard_is_mine
evidence="SwiftUI button toggled bound state both ways and AX output followed conditional content"
