# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
before=$("$helper" screen-count)
(( before > 1 )) || skip "second display required"
stimulus "$target" another-display
restore_instruction="reconnect the external display"
prompt_for "Disconnect the external screen carrying Agent Fixture, wait for the windows to reflow, then refocus Person Fixture."
(( $("$helper" screen-count) == before - 1 )) || fail "expected one display to be unplugged"
keyboard_is_mine
target_window
snapshot Alpha
refusal outcome_unknown click "$((w * 35 / 100)),$((h * 84 / 100))"
within is_value "$target/Alpha.clicks" 1
keyboard_is_mine
prompt_for "Reconnect the external display to restore the fixture environment."
restore_instruction=""
need test "$("$helper" screen-count)" = "$before"
evidence="fresh post-hot-plug capture mapped to the target; initial display count restored"
