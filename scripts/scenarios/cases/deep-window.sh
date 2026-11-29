# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start deep
target_window
fd state --full
contains "Deep level 1"
if grep -q "Deep sentinel" "$out"; then
  evidence="the read reached the deepest control"
else
  contains "Some controls may be missing"
  evidence="the read identified its omitted descendants"
fi
keyboard_is_mine
