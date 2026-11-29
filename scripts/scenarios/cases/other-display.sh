# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
(( $("$helper" screen-count) > 1 )) || skip "second display required"
original=$(cat "$target/Alpha.screen")
stimulus "$target" another-display
moved() { [[ $(cat "$target/Alpha.screen") != "$original" ]]; }
within moved
target_window
snapshot Alpha
# A delivered point with no visible effect is not an error: exit 0 and a note.
fd click "$((w * 35 / 100)),$((h * 84 / 100))"
within is_value "$target/Alpha.clicks" 1
equals "$person/Alpha.clicks" 0
keyboard_is_mine
evidence="moved display $original → $(cat "$target/Alpha.screen"); point hit only target"
