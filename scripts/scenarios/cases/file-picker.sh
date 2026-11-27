# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start normal sandbox
printf '%s' "fixture only" >"$target/input-sample.txt"
target_window
stimulus "$target" open
fd state --full
id "input-sample.txt"
fd click "$found"
fd state --full
# Match a button, not the enclosing dialog or label named Open.
opened=$(awk '$1 ~ /^[0-9]+$/ && /button/ && / Open$/ {print $1; exit}' "$out")
[[ $opened =~ ^[0-9]+$ ]] || fail "no Open button in fixture picker"
fd click "$opened"
within is_value "$target/Alpha.sheet" input-sample.txt
equals "$target/input-sample.txt" "fixture only"
keyboard_is_mine
evidence="remote Open returned only the fixture file and left the original intact"
