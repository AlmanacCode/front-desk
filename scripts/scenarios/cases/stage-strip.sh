# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
prompt_for "With Stage Manager already enabled, put Agent Fixture in the strip and leave Person Fixture in front. Use the fixture window only."
read -r native_w native_h <<<"$(cat "$target/Alpha.size")"
read -r thumb_w thumb_h <<<"$("$helper" window-sized "$(cat "$target/Alpha.window")")"
[[ $thumb_w =~ ^[1-9][0-9]*$ && $thumb_h =~ ^[1-9][0-9]*$ ]] || fail "no Stage Manager thumbnail"
(( thumb_w < native_w * 7 / 10 && thumb_h < native_h * 7 / 10 )) || fail "fixture is not in the strip"
keyboard_is_mine
target_window
contains 'Stage Manager shows this window as a thumbnail'
snapshot Alpha
contains 'window contents at capture size'
refusal window_in_stage_manager_strip click 25,50
refusal window_in_stage_manager_strip key Escape
refusal window_in_stage_manager_strip type scratch
refusal window_in_stage_manager_strip scroll 25,50 down
refusal window_in_stage_manager_strip drag 25,50 35,60
equals "$target/Alpha.clicks" 0
id 'Stamp Alpha'
fd click "$found"
within is_value "$target/Alpha.presses" 1
keyboard_is_mine
evidence="strip bounds ${thumb_w}×${thumb_h}; five unsafe input routes refused, semantic stamp delivered"
