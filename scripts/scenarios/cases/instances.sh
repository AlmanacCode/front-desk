# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start
launch "$target_app" "$work/other" normal
if invoke app "$target_app"; then
  fd window Alpha
else
  grep -Fq '[app_ambiguous]' "$err" || fail "expected a pinned instance or explicit ambiguity"
  equals "$target/Alpha.presses" 0
  equals "$work/other/Alpha.presses" 0
  evidence="explicit ambiguity refusal before input; both fixture instances unchanged"
  return
fi
id "Stamp Alpha"
# Selecting this indistinguishable path may become an explicit ambiguity refusal. The current
# fallback must at least keep the original selection and never fan out. A relaunch must not
# cause an existing ID from a dead PID to select the remaining process.
fd click "$found"
one_stamp() {
  local a b
  a=$(cat "$target/Alpha.presses")
  b=$(cat "$work/other/Alpha.presses")
  [[ $((a + b)) == 1 ]]
}
within one_stamp
first=$(cat "$target/Alpha.presses")
second=$(cat "$work/other/Alpha.presses")
need test "$((first + second))" = 1
if [[ $first == 1 ]]; then selected=$target_pid; other=$work/other; else selected=$launched; other=$target; fi
kill "$selected"
gone() { ! kill -0 "$selected" 2>/dev/null; }
within gone
refusal 'app_quit|element_gone|window_not_open|window_not_visible' click "$found"
equals "$other/Alpha.presses" 0
keyboard_is_mine
evidence="only PID $selected received a stamp; its stale ID did not retarget the surviving process"
