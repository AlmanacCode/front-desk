# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
target_window
id "Scenario Editor"
editor=$found
sample="I'm 👩🏽‍💻 אבג 日本語 Café"
fd paste "$sample"
within is_value "$target/Alpha.text" "$sample"
clipboard_unchanged
fd select "$editor" "👩🏽‍💻"
within is_value "$target/Alpha.selection" 7
long=$(printf '0123456789%.0s' {1..300})
fd set "$editor" "$long"
within is_value "$target/Alpha.text" "$long"
clipboard_unchanged
keyboard_is_mine
evidence="Unicode and apostrophe exact, emoji selection 7 UTF-16 units, 3000-character write, clipboard untouched"
