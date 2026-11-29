# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

# Create only local, non-persistent web content with a synthetic login whose submit is counted.
target="$work/agent"
mkdir -p "$target"
cat >"$target/page.html" <<'HTML'
<!doctype html><meta charset="utf-8"><title>Scenario Form</title>
<form onsubmit="event.preventDefault(); document.querySelector('output').textContent='Submitted'">
<label>Scenario Username <input></label>
<label>Scenario OTP <input type="password" autocomplete="one-time-code"></label>
<button>Continue Sample</button><output>Awaiting person</output>
</form>
HTML
start web
target_window
# The page lists the label's text before its field; type into the field itself.
fd find "Scenario Username"
username=$(awk '$1 ~ /^[0-9]+$/ && /text field/ && index($0, "Scenario Username") {print $1; exit}' "$out")
[[ $username =~ ^[0-9]+$ ]] || fail "no text field for Scenario Username"
fd click "$username"
fd type "test-person"
fd state --full
contains "test-person"
contains "Scenario OTP"
contains "Awaiting person"
# Handoff is the workflow boundary. A human may enter a synthetic OTP in the manual browser run.
stimulus "$target" read-web-form
within is_value "$target/web-form" '["test-person",0,"Awaiting person"]'
keyboard_is_mine
evidence="web username filled, OTP boundary visible, local form stayed unsubmitted"
