// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

// MV3 background service worker for Front Desk's zero-flag multi-profile browser layer.
// Connects directly to `Front Desk.app` via Chrome Native Messaging (`com.usealmanac.frontdesk.browser`),
// keeps itself alive with an offscreen document while active, and executes CDP commands on any
// tab in this Chrome profile (including background tabs with `active: false`).

import * as cdp from "./cdp.js";
import * as tx from "./tx.js";

const NATIVE_HOST = "com.usealmanac.frontdesk.browser";
const INSTANCE_KEY = "frontDeskExtensionInstanceId";
const GROUP_TITLE = "Front Desk";
const GROUP_COLOR = "pink";

let port = null;
let reconnectTimer = null;
let instanceId = null;
let agentTabGroupByWindow = new Map(); // windowId -> groupId
const suppressUserActedUntil = new Map(); // tabId -> timestamp ms (ignores our own CDP trusted events)

async function getInstanceId() {
  if (instanceId) return instanceId;
  const stored = await chrome.storage.local.get(INSTANCE_KEY);
  if (stored?.[INSTANCE_KEY]) {
    instanceId = stored[INSTANCE_KEY];
    return instanceId;
  }
  instanceId = crypto.randomUUID();
  await chrome.storage.local.set({ [INSTANCE_KEY]: instanceId });
  return instanceId;
}

async function ensureOffscreen() {
  try {
    const existing = await chrome.runtime.getContexts({
      contextTypes: ["OFFSCREEN_DOCUMENT"],
      documentUrls: [chrome.runtime.getURL("offscreen.html")],
    });
    if (existing.length > 0) return;
    await chrome.offscreen.createDocument({
      url: "offscreen.html",
      reasons: ["BLOBS"],
      justification: "Keep Front Desk native messaging pipe alive while an agent operates browser tabs.",
    });
  } catch {
    // Offscreen may already exist or be unavailable on older builds; alarms still back it up.
  }
}

function send(message) {
  if (!port) return;
  try {
    port.postMessage(message);
  } catch {
    scheduleReconnect();
  }
}

cdp.setCallbacks({
  onLiveFrame(tabId, jpegBase64, metadata) {
    send({
      event: "screencast_frame",
      tabId,
      jpegBase64,
      width: Math.round(metadata.deviceWidth || 640),
      height: Math.round(metadata.deviceHeight || 420),
    });
  },
  onDetach(tabId, reason) {
    cdp.hideOverlay(tabId).catch(() => {});
    send({ event: "tab_detached", tabId, reason });
  },
});

async function sendHello() {
  const [id, fileAccess, tabs] = await Promise.all([
    getInstanceId(),
    chrome.extension.isAllowedFileSchemeAccess().catch(() => false),
    listTabs(),
  ]);
  send({
    event: "hello",
    instanceId: id,
    extensionId: chrome.runtime.id,
    version: chrome.runtime.getManifest().version,
    fileAccessAllowed: Boolean(fileAccess),
    tabs,
  });
}

function connectNative() {
  if (port) return;
  try {
    port = chrome.runtime.connectNative(NATIVE_HOST);
  } catch {
    scheduleReconnect();
    return;
  }
  port.onMessage.addListener((msg) => {
    handleIncoming(msg).catch((err) => {
      if (msg?.id != null) {
        send({ id: msg.id, error: String(err?.message || err) });
      }
    });
  });
  port.onDisconnect.addListener(() => {
    port = null;
    cdp.detachAll().catch(() => {});
    scheduleReconnect();
  });
  ensureOffscreen();
  sendHello().catch(() => {});
}

function scheduleReconnect() {
  if (reconnectTimer) return;
  reconnectTimer = setTimeout(() => {
    reconnectTimer = null;
    connectNative();
  }, 2000);
}

async function listTabs() {
  const tabs = await chrome.tabs.query({});
  return tabs
    .filter((t) => t.id != null)
    .map((t) => ({
      tabId: t.id,
      windowId: t.windowId,
      title: t.title || "",
      url: t.url || "",
      active: Boolean(t.active),
      pinned: Boolean(t.pinned),
      groupId: t.groupId ?? -1,
      attached: cdp.isAttached(t.id),
    }));
}

async function addToAgentGroup(tab) {
  if (!chrome.tabGroups || tab.id == null || tab.windowId == null) return;
  try {
    let groupId = agentTabGroupByWindow.get(tab.windowId);
    if (groupId != null) {
      try {
        await chrome.tabs.group({ groupId, tabIds: [tab.id] });
        return;
      } catch {
        agentTabGroupByWindow.delete(tab.windowId);
      }
    }
    groupId = await chrome.tabs.group({ tabIds: [tab.id] });
    agentTabGroupByWindow.set(tab.windowId, groupId);
    await chrome.tabGroups.update(groupId, { title: GROUP_TITLE, color: GROUP_COLOR });
  } catch {
    // Tab grouping is a visual courtesy; never fail tab creation over it.
  }
}

async function waitForTabLoad(tabId, timeoutMs = 12_000) {
  const current = await chrome.tabs.get(tabId);
  if (current.status === "complete") return current;
  return await new Promise((resolve) => {
    let done = false;
    const finish = async () => {
      if (done) return;
      done = true;
      chrome.tabs.onUpdated.removeListener(listener);
      clearTimeout(timer);
      resolve(await chrome.tabs.get(tabId).catch(() => current));
    };
    const listener = (updatedId, changeInfo) => {
      if (updatedId === tabId && changeInfo.status === "complete") finish();
    };
    const timer = setTimeout(finish, timeoutMs);
    chrome.tabs.onUpdated.addListener(listener);
  });
}

async function handleIncoming(msg) {
  if (!msg || typeof msg !== "object") return;
  if (msg.event === "bridge_reconnected") {
    await sendHello();
    return;
  }
  const { id, method, params = {} } = msg;
  if (id == null || !method) return;

  const inputMethods = new Set([
    "tab.click",
    "tab.set",
    "tab.type",
    "tab.paste",
    "tab.key",
    "tab.scroll",
    "tab.drag",
    "tab.upload",
    "tab.tx",
  ]);
  const isInput = inputMethods.has(method) && params.tabId != null;
  if (isInput) suppressUserActedUntil.set(params.tabId, Date.now() + 30_000);
  try {
    const result = await dispatch(method, params);
    if (isInput) suppressUserActedUntil.set(params.tabId, Date.now() + 300);
    send({ id, result });
  } catch (err) {
    if (isInput) suppressUserActedUntil.set(params.tabId, Date.now() + 300);
    send({ id, error: String(err?.message || err) });
  }
}

async function dispatch(method, params) {
  switch (method) {
    case "ping": {
      const fileAccess = await chrome.extension.isAllowedFileSchemeAccess().catch(() => false);
      return { ok: true, fileAccessAllowed: Boolean(fileAccess), attachedTabs: cdp.attachedTabIds() };
    }
    case "tabs.list":
      return { tabs: await listTabs() };

    case "tabs.open": {
      const url = params.url || "about:blank";
      const active = Boolean(params.foreground);
      const tab = await chrome.tabs.create({ url, active });
      if (params.group !== false) addToAgentGroup(tab).catch(() => {});
      if (params.attach) {
        await cdp.ensureAttached(tab.id);
      }
      const loaded = url === "about:blank" ? tab : await tx.waitForInteractive(tab.id, 10_000, url);
      if (params.attach && !active && params.liveStream !== false) {
        cdp.startLiveStream(loaded.id).catch(() => {});
      }
      const out = {
        tabId: loaded.id,
        windowId: loaded.windowId,
        title: loaded.title || "",
        url: loaded.url || url,
        active: Boolean(loaded.active),
      };
      if (params.returnState) {
        out.state = await cdp.readState(loaded.id, loaded, { compact: true });
      }
      return out;
    }

    case "tab.tx": {
      const startedAt = Date.now();
      const deadlineAt = typeof params.budgetMs === "number" && params.budgetMs > 0
        ? startedAt + params.budgetMs
        : null;
      const remainingMs = () => deadlineAt == null ? null : Math.max(0, deadlineAt - Date.now());
      let tabId = params.tabId;
      let opened = false;
      if (tabId == null) {
        const url = params.url || "about:blank";
        const active = Boolean(params.foreground);
        const tab = await chrome.tabs.create({ url, active });
        opened = true;
        tabId = tab.id;
        if (params.group !== false) addToAgentGroup(tab).catch(() => {});
        await cdp.ensureAttached(tabId);
        if (!active) cdp.startLiveStream(tabId).catch(() => {});
        if (url !== "about:blank") {
          const navTimeout = remainingMs() == null ? 10_000 : Math.min(10_000, Math.max(500, remainingMs()));
          await tx.waitForInteractive(tabId, navTimeout, url);
        }
      }
      suppressUserActedUntil.set(tabId, Date.now() + 30_000);
      try {
        const res = await tx.runTransaction(tabId, params.steps || [], {
          nameTag: params.nameTag || "Front Desk",
          closeAfter: Boolean(params.closeAfter),
          deadlineAt,
        });
        res.opened = opened;
        return res;
      } finally {
        suppressUserActedUntil.set(tabId, Date.now() + 300);
      }
    }

    case "tabs.parallel": {
      const tasks = Array.isArray(params.tasks) ? params.tasks : [];
      const nameTag = params.nameTag || "Front Desk";
      const startedAt = Date.now();
      const deadlineAt = typeof params.budgetMs === "number" && params.budgetMs > 0
        ? startedAt + params.budgetMs
        : null;
      const results = await Promise.all(
        tasks.map(async (item, index) => {
          let tabId = item.tabId ?? null;
          let opened = false;
          let closed = false;
          try {
            if (tabId == null) {
              const url = item.url || "about:blank";
              const tab = await chrome.tabs.create({ url, active: false });
              tabId = tab.id;
              opened = true;
              addToAgentGroup(tab).catch(() => {});
              await cdp.ensureAttached(tabId);
              if (url !== "about:blank") {
                const requestedNav = item.timeoutMs || 10_000;
                const rem = deadlineAt == null ? requestedNav : Math.max(500, deadlineAt - Date.now());
                await tx.waitForInteractive(tabId, Math.min(requestedNav, rem), url);
              }
            }
            const steps = Array.isArray(item.steps) && item.steps.length > 0
              ? item.steps
              : [{ op: "read", what: item.read || "affordances" }];
            const res = await tx.runTransaction(tabId, steps, {
              nameTag,
              closeAfter: item.close !== false,
              deadlineAt,
            });
            closed = Boolean(res.closed);
            return { index, url: item.url || res.url, ...res };
          } catch (err) {
            return { index, url: item.url || "", ok: false, reason: String(err?.message || err) };
          } finally {
            if (opened && tabId != null && item.close !== false && !closed) {
              await cdp.detach(tabId).catch(() => {});
              await chrome.tabs.remove(tabId).catch(() => {});
            }
          }
        })
      );
      return { ok: results.every((r) => r.ok), durationMs: Date.now() - startedAt, results };
    }

    case "tab.read": {
      return { value: await tx.readInPage(params.tabId, { what: params.what || "affordances", selector: params.selector }) };
    }

    case "tab.network": {
      await cdp.ensureAttached(params.tabId);
      return { requests: cdp.getNetworkLog(params.tabId) };
    }

    case "tab.fetch": {
      await cdp.ensureAttached(params.tabId);
      return await tx.fetchInPage(params.tabId, {
        url: params.url,
        method: params.method || "GET",
        headers: params.headers || {},
        body: params.body ?? null,
      });
    }

    case "extension.reload": {
      setTimeout(() => chrome.runtime.reload(), 50);
      return { ok: true };
    }

    case "tabs.focus": {
      const tab = await chrome.tabs.update(params.tabId, { active: true });
      if (tab?.windowId != null) {
        await chrome.windows.update(tab.windowId, { focused: true }).catch(() => {});
      }
      return { ok: true };
    }

    case "tabs.close":
      await cdp.detach(params.tabId);
      await chrome.tabs.remove(params.tabId);
      return { ok: true };

    case "tab.attach":
      await cdp.ensureAttached(params.tabId);
      if (params.nameTag) {
        await cdp.ensureOverlay(params.tabId);
        await chrome.scripting
          .executeScript({
            target: { tabId: params.tabId },
            func: (tag) => globalThis.__frontDeskOverlay?.show(tag),
            args: [params.nameTag],
          })
          .catch(() => {});
      }
      return { ok: true };

    case "tab.detach":
      await cdp.hideOverlay(params.tabId);
      await cdp.detach(params.tabId);
      return { ok: true };

    case "tab.detachAll":
      for (const tabId of cdp.attachedTabIds()) {
        await cdp.hideOverlay(tabId);
      }
      await cdp.detachAll();
      return { ok: true };

    case "tab.state": {
      const tab = await chrome.tabs.get(params.tabId);
      return await cdp.readState(params.tabId, tab);
    }

    case "tab.screenshot":
      return await cdp.captureScreenshot(params.tabId, { quality: params.quality || 80 });

    case "tab.screencast.start":
      await cdp.startLiveStream(params.tabId, params);
      return { ok: true };

    case "tab.screencast.stop":
      await cdp.stopLiveStream(params.tabId);
      return { ok: true };

    case "tab.click":
      return await cdp.click(params.tabId, params);

    case "tab.set":
      await cdp.setValue(params.tabId, params);
      return { ok: true };

    case "tab.type":
    case "tab.paste":
      await cdp.insertText(params.tabId, params.text || "");
      return { ok: true };

    case "tab.key":
      await cdp.pressKeys(params.tabId, params.chords || []);
      return { ok: true };

    case "tab.scroll":
      await cdp.scroll(params.tabId, params);
      return { ok: true };

    case "tab.drag":
      await cdp.drag(params.tabId, params);
      return { ok: true };

    case "tab.upload":
      return await cdp.uploadFiles(params.tabId, params);

    case "tab.goto": {
      await chrome.tabs.update(params.tabId, { url: params.url });
      const loaded = await tx.waitForInteractive(params.tabId, 12_000, params.url || "");
      return { title: loaded.title || "", url: loaded.url || params.url };
    }

    case "tab.back":
      await chrome.tabs.goBack(params.tabId);
      await waitForTabLoad(params.tabId, 8_000);
      return { ok: true };

    case "tab.forward":
      await chrome.tabs.goForward(params.tabId);
      await waitForTabLoad(params.tabId, 8_000);
      return { ok: true };

    case "tab.reload":
      await chrome.tabs.reload(params.tabId);
      await waitForTabLoad(params.tabId, 10_000);
      return { ok: true };

    case "tab.eval":
      return { value: await cdp.evalJS(params.tabId, params.expression || "") };

    case "tab.readSelection": {
      await cdp.ensureOverlay(params.tabId);
      const res = await chrome.scripting.executeScript({
        target: { tabId: params.tabId },
        func: (maxChars) => globalThis.__frontDeskOverlay?.readSelection(maxChars) || { selectedText: null },
        args: [params.maxChars || 4000],
      });
      return res?.[0]?.result || { selectedText: null };
    }

    case "tab.webmcp.list": {
      await cdp.ensureOverlay(params.tabId);
      const res = await chrome.scripting.executeScript({
        target: { tabId: params.tabId },
        func: () => globalThis.__frontDeskOverlay?.listWebMCP(),
      });
      return res?.[0]?.result || { supported: false, tools: [] };
    }

    case "tab.webmcp.call": {
      await cdp.ensureOverlay(params.tabId);
      const res = await chrome.scripting.executeScript({
        target: { tabId: params.tabId },
        func: (name, input) => globalThis.__frontDeskOverlay?.callWebMCP(name, input),
        args: [params.tool, params.input ?? {}],
      });
      return { value: res?.[0]?.result ?? null };
    }

    default:
      throw new Error(`Unknown browser method: ${method}`);
  }
}

chrome.runtime.onMessage.addListener((msg, sender) => {
  if (msg?.type === "keepalive") return;
  if (msg?.type === "user_acted" && sender.tab?.id != null) {
    const tabId = sender.tab.id;
    const suppressedUntil = suppressUserActedUntil.get(tabId) || 0;
    if (Date.now() < suppressedUntil) return;
    send({ event: "user_acted", tabId, kind: msg.kind || "click" });
  }
});

chrome.alarms.create("frontdesk-keepalive", { periodInMinutes: 0.4 });
chrome.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name === "frontdesk-keepalive" && !port) connectNative();
});

chrome.runtime.onStartup.addListener(() => connectNative());
chrome.runtime.onInstalled.addListener(() => connectNative());

connectNative();
