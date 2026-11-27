# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

fault_bundle
start
target_window
id "Stamp Alpha"
stamp=$found
read -r engine <"$engine_record"
[[ $engine =~ ^[1-9][0-9]*$ ]] || fail "missing recorded engine PID"
[[ $("$helper" executable "$engine") == "$app_bundle/Contents/MacOS/computer-use-engine" ]] ||
  fail "recorded PID does not match selected test engine"
printf 'click %s\nclick %s\n' "$stamp" "$stamp" >"$work/batch"
"$bin" <"$work/batch" >"$out" 2>"$err" &
batch=$!
jobs+=("$batch")
within is_value "$target/Alpha.presses" 1
kill -KILL "$engine"
status=0
wait "$batch" || status=$?
jobs=()
(( status != 0 )) || fail "batch claimed success after an engine SIGKILL"
grep -Eq '\[(outcome_unknown|element_gone|computer_not_running|internal_error|deadline_reached)\]' "$err" ||
  fail "batch did not report engine interruption"
equals "$target/Alpha.presses" 1
# Recovery is a fresh read, never a replay of the interrupted command.
recovered() { invoke app "$target_app"; }
within recovered
id "Stamp Alpha"
[[ $found != "$stamp" ]] || fail "engine generation reused the old element ID"
fd click "$found"
within is_value "$target/Alpha.presses" 2
keyboard_is_mine
evidence="engine PID $engine died after first stamp; no replay, new element ID and fresh action succeeded"
