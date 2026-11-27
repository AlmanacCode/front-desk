# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

start normal protected
refusal app_protected app "$target_app"
need test ! -s "$out"
equals "$target/Alpha.presses" 0
equals "$target/keys" 0
keyboard_is_mine
evidence="fixture under the protected agent bundle prefix yielded neither state nor input"
