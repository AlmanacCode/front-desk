# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
target_window
snapshot baseline
restore_instruction="re-enable Screen Recording for the disposable Front Desk install"
prompt_for "Turn off Screen Recording for the disposable Front Desk install. Relaunch only if macOS requires it, then return here."
fd app "$target_app"
contains 'Window "Alpha"'
id "Stamp Alpha"
fd click "$found"
within is_value "$target/Alpha.presses" 1
# With recording revoked, the screenshot must be refused or explicitly marked unavailable.
if invoke screenshot --out "$work/revoked.jpg"; then
  need test ! -s "$work/revoked.jpg"
  contains "unavailable"
else
  need test ! -s "$work/revoked.jpg"
fi
prompt_for "Restore Screen Recording for that same bundle, and relaunch if macOS requires it."
restore_instruction=""
fd app "$target_app"
snapshot recovered
evidence="AX press worked without recording, no revoked capture was written, and capture recovered"
