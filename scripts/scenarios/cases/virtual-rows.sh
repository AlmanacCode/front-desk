# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start rows
target_window
id "Sample Row 0"
snapshot Alpha
fd scroll "$((w / 2)),$((h / 2))" down 2
changed() { [[ $(cat "$target/Alpha.row") != "Sample Row 0" ]]; }
within changed
row=$(cat "$target/Alpha.row")
id "$row"
keyboard_is_mine
evidence="scroll replaced viewport row 0 with '$row', find returned fresh ID $found"
