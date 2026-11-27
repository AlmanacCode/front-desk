# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

"$helper" self-check >"$out"
contains "fixture helper linked"
"$bin" --help >"$out"
contains "Part of Front Desk"
evidence="compiled and linked fixture, CLI help identified Front Desk"
