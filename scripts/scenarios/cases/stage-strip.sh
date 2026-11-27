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
snapshot Alpha
(( w > thumb_w * 2 && h > thumb_h * 2 )) || fail "capture was thumbnail-sized: ${w}×${h}"
fd click "$((w * 35 / 100)),$((h * 84 / 100))"
within is_value "$target/Alpha.clicks" 1
keyboard_is_mine
evidence="strip bounds ${thumb_w}×${thumb_h}, screenshot ${w}×${h}, exact canvas hit with no foreground switch"
