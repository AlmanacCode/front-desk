# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
prompt_for "Move the Agent Fixture window to a different Space, then return to Person Fixture on this Space. Leave both open."
within fixture_window_is_on_screen false
keyboard_is_mine
target_window
snapshot Alpha
if invoke key End; then
  within is_value "$target/keys" 1
else
  grep -Fq '[window_not_visible]' "$err" || fail "untyped refusal for off-Space key"
  equals "$target/keys" 0
fi
within fixture_window_is_on_screen false
keyboard_is_mine
evidence="other-Space window captured; key landed only there or was refused, Space did not switch"
