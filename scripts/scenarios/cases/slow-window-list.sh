# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start two
app_id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$target_app/Contents/Info.plist")
list_windows() {
  fd js <<< "computer.app('$app_id', {emit:false}).windows()"
  contains "Alpha"
  contains "Beta"
}
list_windows
stimulus "$target" slow-child-roles
list_windows
keyboard_is_mine
evidence="both background windows stayed discoverable with slow child roles"
