# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

fail() { echo "FAIL $name: $*" >&2; exit 1; }
fixture_error() { echo "HARNESS $name: $*" >&2; exit 70; }
skip() { echo "SKIP $name: $*"; exit 77; }
need() { "$@" || fail "assertion: $*"; }

cleanup() {
  local result=$? pid session attempt
  trap - EXIT
  if [[ -n ${FD_SCENARIO_TEARDOWN_FILE:-} ]]; then
    : > "$FD_SCENARIO_TEARDOWN_FILE" || fixture_error "could not mark fixture teardown"
  fi
  if [[ -n ${restore_instruction:-} ]]; then
    echo "Restore the test environment: $restore_instruction" >&2
  fi
  if [[ $setup == yes ]]; then
    for pid in ${jobs[@]+"${jobs[@]}"}; do kill "$pid" 2>/dev/null || true; done
    for pid in ${jobs[@]+"${jobs[@]}"}; do wait "$pid" 2>/dev/null || true; done
    for pid in ${pids[@]+"${pids[@]}"}; do kill -CONT "$pid" 2>/dev/null || true; kill "$pid" 2>/dev/null || true; done
    for pid in ${pids[@]+"${pids[@]}"}; do
      for attempt in {1..20}; do
        kill -0 "$pid" 2>/dev/null || break
        sleep 0.05
      done
      if kill -0 "$pid" 2>/dev/null; then kill -KILL "$pid" 2>/dev/null || true; fi
    done
    for session in ${sessions[@]+"${sessions[@]}"}; do CODEX_THREAD_ID=$session "$bin" end >/dev/null 2>&1 || true; done
  fi
  case $result in
    0) rm -rf "$work";;
    *) echo "Evidence retained at $work" >&2
       if [[ -s "$err" ]]; then sed -n '1,4p' "$err" >&2; fi;;
  esac
  exit "$result"
}

# One transcript per case. Keep stdout and stderr separate for assertions.
invoke() {
  if [[ -n ${FD_SCENARIO_ACTIONS_FILE:-} && ! -e $FD_SCENARIO_ACTIONS_FILE ]]; then
    : > "$FD_SCENARIO_ACTIONS_FILE" || fixture_error "could not mark the first computer command"
  fi
  printf '\n> computer %q' "$1" >>"$transcript"
  printf ' %q' "${@:2}" >>"$transcript"
  printf '\n' >>"$transcript"
  local status=0
  "$bin" "$@" >"$out" 2>"$err" || status=$?
  cat "$out" "$err" >>"$transcript"
  printf 'exit=%s\n' "$status" >>"$transcript"
  return "$status"
}
fd() { invoke "$@" || fail "computer $* exited $?"; }
refusal() {
  local types=$1 status=0
  shift
  invoke "$@" || status=$?
  (( status != 0 )) && grep -Eq "\[($types)\]" "$err" || fail "computer $*: expected [$types], exit $status"
}
contains() { grep -Fq -- "$1" "$out" || fail "output missing '$1'"; }
# The output names the window it is about: `Window "Alpha" in …` on a first read, or
# `No changes in window "Alpha".` / `Updates in window "Alpha" …` once the agent has seen it.
shows_window() {
  grep -Fq -- "Window \"$1\"" "$out" || grep -Fq -- "window \"$1\"" "$out" || fail "output is not about window \"$1\""
}
element() { awk -v label="$1" '$1 ~ /^[0-9]+$/ && index($0,label) {print $1; exit}' "$out"; }
id() {
  fd find "$1"
  found=$(element "$1")
  [[ $found =~ ^[0-9]+$ ]] || fail "no element ID for $1"
}
within() {
  local attempt
  for attempt in {1..100}; do
    "$@" && return 0
    sleep 0.1
  done
  fail "timed out: $*"
}
is_value() { [[ -f "$1" && $(cat "$1") == "$2" ]]; }
is_file() { [[ -f "$1" ]]; }
equals() {
  local actual
  actual=$(cat "$1") || fail "missing fixture evidence $1"
  [[ $actual == "$2" ]] || fail "${1##*/} expected '$2', got '${actual:0:160}'"
}
focus_is() {
  local focus
  focus=$("$helper" focus) || fixture_error "could not read keyboard ownership"
  [[ $focus != *" unknown" ]] || fixture_error "keyboard ownership is unavailable"
  [[ $focus == "$1 $1" ]]
}
keyboard_is_mine() {
  focus_is "$person_pid" || fail "front/key focus $("$helper" focus), wanted $person_pid twice"
}
clipboard_unchanged() {
  [[ $("$helper" clipboard-count) == "$clip" ]] || fail "pasteboard changed from count $clip"
}

bundle() {
  local path=$1 title=$2 kind=$3 identifier
  identifier="local.frontdesk.scenario.${work##*.}.$kind"
  [[ $kind != protected ]] || identifier="com.openai.codex.scenario.${work##*.}"
  mkdir -p "$path/Contents/MacOS"
  cp "$helper" "$path/Contents/MacOS/Fixture"
  cat >"$path/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$identifier</string>
<key>CFBundleName</key><string>$title</string>
<key>CFBundleDisplayName</key><string>$title</string>
<key>CFBundleExecutable</key><string>Fixture</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
  if [[ $kind == sandbox ]]; then
    cat >"$work/entitlements" <<PLIST
<plist version="1.0"><dict>
<key>com.apple.security.app-sandbox</key><true/>
<key>com.apple.security.files.user-selected.read-write</key><true/>
<key>com.apple.security.temporary-exception.files.absolute-path.read-write</key>
<array><string>$(cd "$work" && pwd -P)/agent/</string></array>
</dict></plist>
PLIST
    codesign --force --sign - --entitlements "$work/entitlements" "$path" >>"$transcript" 2>&1 ||
      fixture_error "fixture signing"
  else
    codesign --force --sign - "$path" >>"$transcript" 2>&1 || fixture_error "fixture signing"
  fi
}
launch() {
  local app=$1 folder=$2 mode=$3
  mkdir -p "$folder"
  # Exec the bundle binary directly so cleanup knows the exact child PID, even if launch fails.
  "$app/Contents/MacOS/Fixture" "$folder" "$mode" >>"$folder/launch.log" 2>&1 &
  launched=$!
  pids+=("$launched")
  local attempt
  for attempt in {1..100}; do
    if is_value "$folder/pid" "$launched" && is_file "$folder/Alpha.text"; then return; fi
    kill -0 "$launched" 2>/dev/null || break
    sleep 0.1
  done
  fixture_error "fixture did not start ($folder/launch.log)"
}
start() {
  local mode=${1:-normal} kind=${2:-plain}
  target="$work/agent"
  person="$work/person"
  target_app="$work/Agent Fixture.app"
  person_app="$work/Person Fixture.app"
  setup=yes
  mkdir -p "$target"
  bundle "$target_app" "Agent Fixture" "$kind"
  bundle "$person_app" "Person Fixture" "person"
  launch "$person_app" "$person" person
  person_pid=$launched
  # With Stage Manager on, a window an app shows while it is behind goes to the strip, where only
  # element actions reach it. Stage Manager keeps one stage per display: the person's app moves to
  # another display, the agent fixture comes forward once on its own (setup, before any command),
  # and then the person's app takes the front on its display without moving the fixture off stage.
  local staged=no
  if stage_manager && (( $("$helper" screen-count) > 1 )); then
    stimulus "$person" another-display
    staged=yes
  fi
  launch "$target_app" "$target" "$mode"
  target_pid=$launched
  if [[ $staged == yes ]]; then stimulus "$target" focus; fi
  stimulus "$person" focus
  within focus_is "$person_pid"
  activations=$(cat "$target/activations")
  pointer=$("$helper" where)
  clip=$("$helper" clipboard-count)
}
stimulus() {
  local folder=$1 command=$2 mark=
  case $command in
    focus|focus-beta|full-screen)
      if [[ -n ${FD_SCENARIO_FOCUS_DIR:-} ]]; then
        mark=$(mktemp "$FD_SCENARIO_FOCUS_DIR/$(cat "$folder/pid").XXXXXXXX") ||
          fixture_error "could not mark deliberate fixture focus"
      fi;;
  esac
  printf '%s' "$command" >"$folder/command-next"
  mv "$folder/command-next" "$folder/command"
  within test ! -e "$folder/command"
  if [[ -n $mark ]]; then : > "$mark.done" || fixture_error "could not finish fixture focus marker"; fi
}
snapshot() {
  local window=$1
  fd screenshot --out "$work/$window.jpg"
  pixels=$(sips -g pixelWidth -g pixelHeight "$work/$window.jpg")
  w=$(awk '/pixelWidth:/ {print $2}' <<<"$pixels")
  h=$(awk '/pixelHeight:/ {print $2}' <<<"$pixels")
  [[ $w =~ ^[1-9][0-9]*$ && $h =~ ^[1-9][0-9]*$ ]] || fail "invalid screenshot dimensions"
}
target_window() {
  fd app "$target_app"
  fd window "${1:-Alpha}"
  shows_window "${1:-Alpha}"
}
stage_manager() { [[ $(defaults read com.apple.WindowManager GloballyEnabled 2>/dev/null) == 1 ]]; }
prompt_for() {
  [[ ${FD_SCENARIO_ASSISTED:-0} == 1 && -t 0 ]] ||
    skip "set FD_SCENARIO_ASSISTED=1 with a verifier at the console"
  printf '%s\nPress Return in this terminal once ready.\n' "$*" >&2
  read -r </dev/tty
}

fixture_window_is_on_screen() {
  [[ $("$helper" window-onscreen "$(cat "$target/Alpha.window")") == "$1" ]]
}

# Fault scenarios are tied to the exact installed bundle and its executable paths.
fault_bundle() {
  [[ ${FD_SCENARIO_FAULTS:-0} == 1 ]] || skip "set FD_SCENARIO_FAULTS=1 on a disposable test install"
  app_bundle=$(cd "$(dirname "$bin")/../.." && pwd -P)
  if [[ ! -f "$app_bundle/Contents/Info.plist" ]]; then
    skip "set FD_SCENARIO_COMPUTER to the helper inside the disposable .app bundle"
  fi
  bundle_id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app_bundle/Contents/Info.plist")
  bundle_exec=$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$app_bundle/Contents/Info.plist")
  host_path="$app_bundle/Contents/MacOS/$bundle_exec"
  engine_record="$HOME/Library/Application Support/$bundle_id/engine.pid"
}
