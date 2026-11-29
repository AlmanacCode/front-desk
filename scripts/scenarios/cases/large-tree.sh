# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start large
target_window
fd state --full
contains "Bulk fixture row"
need test "$(wc -c <"$out")" -lt 23000
id "Bulk fixture row 1400"
late_id=$found
id "Bulk fixture row 1400"
need test "$late_id" = "$found"
fd find "Repeated sample"
need grep -Eq '^1 of [0-9,]+ elements match\.$' "$out"
keyboard_is_mine
evidence="full inline output was bounded; find reached row 1400 and returned stable ID $late_id"
