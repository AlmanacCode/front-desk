# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start first-mouse
target_window
snapshot Alpha
# Content view is 560×380 plus the title bar. Canvas spans x=160..460,
# around 80–90% down from the screenshot's top edge.
x=$((w * 35 / 100))
y=$((h * 84 / 100))
if ! invoke drag "$x,$y" "$((w * 66 / 100)),$y"; then
  grep -Fq '[outcome_unknown]' "$err" || fail "drag failed before reaching the canvas"
fi
within is_value "$target/Alpha.drags" 1
equals "$target/Alpha.clicks" 0
# The reply cannot confirm delivery. The canvas below witnesses the actual click.
refusal outcome_unknown click "$x,$y"
within is_value "$target/Alpha.clicks" 1
equals "$person/Alpha.clicks" 0
equals "$person/Alpha.drags" 0
keyboard_is_mine
need test "$("$helper" where)" = "$pointer"
evidence="screenshot ${w}×${h}, blue canvas got one click and one drag, pointer unchanged"
