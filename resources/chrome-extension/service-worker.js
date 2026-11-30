// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors
//
// Front Desk's Chrome extension. Front Desk itself never brings an app forward, and a page an agent
// opens through Chrome's own menus or shortcuts makes Chrome take the person's front. A window this
// extension makes with `focused: false` does not: Chrome shows it inactive and macOS leaves the
// person's app in front (with Stage Manager, the window waits in the strip until the person looks).
//
// Chrome runs Front Desk's `computer` program as this extension's native messaging host; that
// program carries Front Desk's orders here and the answers back. The extension reads no page and
// keeps nothing.

const HOST = "com.usealmanac.frontdesk.chrome";
// How long to wait before connecting again after Front Desk's program went away (Chrome starts a
// new one on each connection).
const RECONNECT_MS = 30000;

let port = null;

function connect() {
  if (port) return;
  port = chrome.runtime.connectNative(HOST);
  port.onMessage.addListener(answer);
  port.onDisconnect.addListener(() => {
    port = null;
    setTimeout(connect, RECONNECT_MS);
  });
  port.postMessage({version: chrome.runtime.getManifest().version});
}

async function answer(order) {
  const reply = {id: order.id};
  try {
    const open = order.open;
    if (!open || typeof open.url !== "string") throw new Error("unknown order");
    const options = {url: open.url, focused: false, type: "normal"};
    for (const key of ["left", "top", "width", "height"]) {
      if (Number.isInteger(open[key])) options[key] = open[key];
    }
    const made = await chrome.windows.create(options);
    reply.window = {id: made.id, left: made.left, top: made.top, width: made.width, height: made.height};
  } catch (error) {
    reply.error = String(error && error.message ? error.message : error);
  }
  if (port) port.postMessage(reply);
}

chrome.runtime.onStartup.addListener(connect);
chrome.runtime.onInstalled.addListener(connect);
connect();
