# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

chrome=${FD_SCENARIO_CHROME_APP:-"/Applications/Google Chrome.app"}
binary_name=$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$chrome/Contents/Info.plist" 2>/dev/null) \
  || skip "Google Chrome is required"
executable="$chrome/Contents/MacOS/$binary_name"
[[ -x $executable ]] || skip "Google Chrome is required"
start
title="Front Desk Chromium ${work##*.}"
cat >"$work/chromium.html" <<HTML
<!doctype html><meta charset="utf-8"><title>$title</title>
<label for="draft">Scenario Browser Draft</label><input id="draft">
<button id="record" onclick="document.querySelector('output').textContent='Recorded only in fixture'">Record Sample</button>
<output>Waiting</output>
<div role="menubar">
  <button id="file" role="menuitem" aria-haspopup="menu" aria-expanded="false">Fixture File</button>
</div>
<div role="menu" id="choices" hidden>
  <button id="import" role="menuitem">Fixture Import</button>
</div>
<div role="dialog" aria-label="Fixture import dialog" id="dialog" hidden></div>
<script>
// A focus change or an AX press that dispatches only 'click' cannot open either control.
const choices = document.querySelector('#choices');
const file = document.querySelector('#file');
const dialog = document.querySelector('#dialog');
let opened = 0;
let imported = 0;
let pressed = null;
for (const item of document.querySelectorAll('[role=menuitem]')) {
  item.addEventListener('pointerdown', event => {
    pressed = event.isTrusted && event.button === 0 ? item : null;
  });
  item.addEventListener('pointerup', event => {
    if (pressed !== item || !event.isTrusted || event.button !== 0) return;
    pressed = null;
    if (item === file) {
      opened++;
      choices.hidden = false;
      file.setAttribute('aria-expanded', 'true');
    } else {
      imported++;
      choices.hidden = true;
      file.setAttribute('aria-expanded', 'false');
      dialog.hidden = false;
      dialog.textContent = 'Menu opened ' + opened + ' and Import chosen ' + imported;
    }
  });
}
</script>
HTML
# Chrome's own singleton is per profile path. Explicitly target only the tab title this case owns.
# The disposable profile has no saved credentials. Keep it out of the user's login keychain.
"$executable" --user-data-dir="$work/profile" --use-mock-keychain --password-store=basic --disable-background-networking --no-first-run \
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
id "Fixture File"
fd click "$found"
keyboard_is_mine
id "Fixture Import"
fd click "$found"
keyboard_is_mine
fd state --full
contains "Menu opened 1 and Import chosen 1"
evidence="background Chrome received exact text and one pointer click on each page menu control"
