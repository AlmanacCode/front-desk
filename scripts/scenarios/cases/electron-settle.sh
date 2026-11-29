# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

electron=${FD_SCENARIO_ELECTRON_APP:-}
[[ -d "$electron/Contents/MacOS" ]] || skip "set FD_SCENARIO_ELECTRON_APP to a stock Electron .app"
executable="$electron/Contents/MacOS/Electron"
[[ -x $executable ]] || skip "stock Electron executable missing"
start
title="Front Desk Electron ${work##*.}"
mkdir -p "$work/electron"
cat >"$work/electron/main.cjs" <<'JS'
const { app, BrowserWindow } = require("electron");
const path = require("node:path");
app.setPath("userData", path.join(__dirname, "profile"));
app.whenReady().then(() => {
  const window = new BrowserWindow({ width: 640, height: 420, show: false });
  window.loadFile(path.join(__dirname, "panel.html"));
  window.once("ready-to-show", () => window.showInactive());
});
app.on("window-all-closed", () => app.quit());
JS
cat >"$work/electron/panel.html" <<HTML
<!doctype html><meta charset="utf-8"><title>$title</title>
<button onclick="change()">Open Sample Workspace</button>
<output id="status">Original workspace</output>
<script>
let calls = 0;
function change() {
  const call = ++calls;
  for (let index = 0; index < 6; index++) {
    setTimeout(() => statusText(index, call), index * 110);
  }
}
function statusText(index, call) {
  document.querySelector('#status').textContent =
    index < 5 ? 'Loading sample ' + index : 'Ready sample ' + call;
}
</script>
HTML
# Enable the renderer tree from startup so macOS can observe its live status region.
"$executable" --force-renderer-accessibility "$work/electron/main.cjs" >"$work/electron.log" 2>&1 &
pids+=("$!")
electron_ready() {
  invoke app "$electron" && invoke window "$title" && invoke state --full && grep -Fq "Open Sample Workspace" "$out"
}
within electron_ready
id "Open Sample Workspace"
started=$SECONDS
fd click "$found"
elapsed=$((SECONDS - started))
contains "Ready sample 1"
keyboard_is_mine
evidence="Electron delayed AX redraws settled to the final workspace, exactly one action in ${elapsed}s"
