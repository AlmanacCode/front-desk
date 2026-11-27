# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

fault_bundle
start
target_window
id "Stamp Alpha"
stamp=$found
read -r engine <"$engine_record"
[[ $engine =~ ^[1-9][0-9]*$ ]] || fail "missing recorded engine PID"
host=$(ps -o ppid= -p "$engine" | tr -d ' ')
[[ $host =~ ^[1-9][0-9]+$ && $("$helper" executable "$host") == "$host_path" ]] ||
  fail "engine parent does not match selected test host"
kill -KILL "$host"
recovered() { invoke app "$target_app"; }
within recovered
id "Stamp Alpha"
[[ $found != "$stamp" ]] || fail "restarted host reused old ID"
refusal 'element_gone|element_unknown' click "$stamp"
equals "$target/Alpha.presses" 0
fd click "$found"
within is_value "$target/Alpha.presses" 1
keyboard_is_mine
evidence="host PID $host restarted; stale ID was harmless and fresh ID worked once"
