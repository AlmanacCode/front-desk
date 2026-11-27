# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
target_window
id "Stamp Alpha"
stamp=$found
prompt_for "After pressing Return here, immediately keep clicking in Person Fixture's blue canvas for 9 seconds."
refusal user_acting click "$stamp" --with super
equals "$target/Alpha.presses" 0
keyboard_is_mine
evidence="physical clicks blocked foreground fallback; target got zero stamps"
