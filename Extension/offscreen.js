// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

// Keeps the MV3 service worker awake while an agent holds tabs or streams live frames.
const HEARTBEAT_MS = 20_000;

setInterval(() => {
  chrome.runtime.sendMessage({ type: "keepalive" }).catch(() => {});
}, HEARTBEAT_MS);
