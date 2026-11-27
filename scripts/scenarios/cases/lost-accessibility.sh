# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
target_window
id "Stamp Alpha"
stamp=$found
restore_instruction="re-enable Accessibility for the disposable Front Desk install"
prompt_for "Turn Accessibility off for Front Desk in the dedicated test account. Leave Screen Recording enabled. Return here while Accessibility is off."
refusal permission_missing click "$stamp"
equals "$target/Alpha.presses" 0
prompt_for "Restore Front Desk Accessibility and return here."
restore_instruction=""
fd app "$target_app"
id "Stamp Alpha"
fd click "$found"
within is_value "$target/Alpha.presses" 1
evidence="revoked Accessibility refused before input; re-grant and fresh read recovered"
