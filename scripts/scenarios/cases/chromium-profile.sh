# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

chrome=${FD_SCENARIO_CHROME_APP:-"/Applications/Google Chrome.app"}
executable="$chrome/Contents/MacOS/Google Chrome"
[[ -x $executable ]] || skip "Google Chrome is required"
start
title="Front Desk Chromium ${work##*.}"
cat >"$work/chromium.html" <<HTML
<!doctype html><meta charset="utf-8"><title>$title</title>
<label for="draft">Scenario Browser Draft</label><input id="draft">
<button id="record" onclick="document.querySelector('output').textContent='Recorded only in fixture'">Record Sample</button>
<output>Waiting</output>
HTML
# Chrome's own singleton is per profile path. Explicitly target only the tab title this case owns.
"$executable" --user-data-dir="$work/profile" --disable-background-networking --no-first-run \
  --no-default-browser-check "file://$work/chromium.html" >"$work/chrome.log" 2>&1 &
pids+=("$!")
browser_ready() { invoke app "$chrome" && invoke window "$title" && grep -Fq "$title" "$out"; }
within browser_ready
stimulus "$person" focus
within focus_is "$person_pid"
fd state --full
id "Scenario Browser Draft"
fd click "$found"
fd type "owned browser text"
fd state --full
contains "owned browser text"
contains "Waiting"
need test -z "$(element 'Recorded only in fixture')"
keyboard_is_mine
evidence="unique Chrome fixture tab got exact text in a temporary profile and did not submit"
