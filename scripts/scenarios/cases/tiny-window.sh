# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
stimulus "$target" tiny
within is_value "$target/Alpha.size" "20 20"
fd app "$target_app"
contains "has no open window"
refusal window_not_open click 1,1
equals "$target/Alpha.clicks" 0
keyboard_is_mine
evidence="20×20 helper was excluded and received no point click"
