# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
target_window
stimulus "$target" secure
within is_value "$target/secure" true
refusal input_blocked type "synthetic-secret"
refusal input_blocked paste "synthetic-secret"
equals "$target/Alpha.password-length" 0
equals "$target/Alpha.text" ""
clipboard_unchanged
stimulus "$target" unsecure
within is_value "$target/secure" false
fd state --full
fd type "safe text"
within is_value "$target/Alpha.text" "safe text"
evidence="secure input refused key and paste paths; ordinary typing recovered"
