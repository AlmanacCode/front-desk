# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
target_window
id "Stamp Alpha"
stamp=$found
stimulus "$target" quit-after-stamp
printf 'click %s\nclick %s\n' "$stamp" "$stamp" >"$work/batch"
invoke_batch_status=0
"$bin" <"$work/batch" >"$out" 2>"$err" || invoke_batch_status=$?
(( invoke_batch_status != 0 )) || fail "batch claimed both actions ran after fixture quit"
grep -Eq '\[(app_quit|element_gone|window_not_open|outcome_unknown|internal_error)\]' "$err" ||
  fail "batch did not report interruption"
gone() { ! kill -0 "$target_pid" 2>/dev/null; }
within gone
equals "$target/Alpha.presses" 1
keyboard_is_mine
evidence="fixture quit after first stamp; its queued second stamp did not run"
