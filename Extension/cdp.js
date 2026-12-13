// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

// Chrome DevTools Protocol driver over `chrome.debugger` for true background tab control:
// - Focus emulation + active web lifecycle keep menus and dropdowns alive in hidden tabs.
// - Two-tier screenshot capture (captureScreenshot with timeout -> startScreencast single-frame
//   fallback) guarantees occluded background tabs never hang.
// - File-chooser interception uploads local files silently with no OS Open panel.

import { Downloads } from "./downloads.js";
import { header, observeUpload, UploadWrites } from "./upload.js";

const ATTACHED = new Map(); // tabId -> { screencastActive, liveStream, lastDialog, overlayInjected, networkLog }
const SCREECAST_WAITERS = new Map(); // tabId -> Array<{ resolve, reject, timer }>
const FILE_CHOOSER_WAITERS = new Map(); // tabId -> Array<{ resolve, reject, timer }>
const UPLOADING = new Set();
let onLiveFrameCallback = null;
let onDetachCallback = null;

export async function getNetworkLog(tabId, guid) {
  const info = ATTACHED.get(tabId);
  return info.downloads.snapshot(info.networkLog, guid);
}

export async function download(tabId, click, deadlineAt) {
  const { downloads, control } = ATTACHED.get(tabId);
  checkControl(tabId, control);
  const guid = await downloads.capture(click, deadlineAt);
  checkControl(tabId, control);
  return guid;
}

export function setCallbacks({ onLiveFrame, onDetach }) {
  onLiveFrameCallback = onLiveFrame;
  onDetachCallback = onDetach;
}

chrome.debugger.onEvent.addListener((source, method, params) => {
  const tabId = source.tabId;
  if (tabId == null) return;
  const info = ATTACHED.get(tabId);

  if (info?.writes && !source.sessionId && params?.requestId) info.writes.observe(method, params);

  // A document editor can live in a child frame. Only page worlds in this
  // debugger session can be addressed by these execution context IDs.
  if (info && !source.sessionId) {
    if (method === "Runtime.executionContextCreated" && params.context.auxData?.isDefault) {
      info.worlds.set(params.context.id, params.context.uniqueId);
    } else if (method === "Runtime.executionContextDestroyed") {
      info.worlds.delete(params.executionContextId);
    } else if (method === "Runtime.executionContextsCleared") {
      info.worlds.clear();
    }
  }

  if (method === "Page.frameNavigated" && info && !params.frame.parentId) {
    info.overlayInjected = false;
    ensureOverlay(tabId).catch(() => {});
  }

  if (method === "Page.screencastFrame" && params) {
    chrome.debugger
      .sendCommand(source, "Page.screencastFrameAck", { sessionId: params.sessionId })
      .catch(() => {});

    const waiters = SCREECAST_WAITERS.get(tabId);
    if (waiters && waiters.length > 0) {
      SCREECAST_WAITERS.delete(tabId);
      for (const w of waiters) {
        clearTimeout(w.timer);
        w.resolve(params);
      }
    }
    if (info?.liveStream && onLiveFrameCallback) {
      onLiveFrameCallback(tabId, params.data, params.metadata || {});
    }
  } else if (method === "Page.fileChooserOpened" && params) {
    const waiters = FILE_CHOOSER_WAITERS.get(tabId);
    if (waiters && waiters.length > 0) {
      FILE_CHOOSER_WAITERS.delete(tabId);
      for (const w of waiters) {
        clearTimeout(w.timer);
        w.resolve(params);
      }
    }
  } else if (method === "Page.javascriptDialogOpening" && params) {
    if (info) {
      info.lastDialog = {
        type: params.type,
        message: params.message || "",
        url: params.url || "",
        at: Date.now(),
      };
    }
    // Never accept a request to discard unsaved work, even if a handler was
    // installed after the departure check or navigation came from a page click.
    chrome.debugger
      .sendCommand(source, "Page.handleJavaScriptDialog", { accept: false })
      .catch(() => {});
  } else if (method === "Page.frameNavigated" && params?.frame && !params.frame.parentId) {
    if (info) info.overlayInjected = false;
  } else if (method === "Page.downloadWillBegin" && params && info) {
    info.networkLog.push(info.downloads.begin(params));
    if (info.networkLog.length > 50) info.networkLog.shift();
  } else if (method === "Page.downloadProgress" && params && info) {
    info.downloads.progress(params);
  } else if (method === "Network.requestWillBeSent" && params && info) {
    const rtype = params.type || "";
    if (rtype === "Fetch" || rtype === "XHR") {
      const req = params.request || {};
      // Signed upload URLs can carry credentials in the path as well as the
      // query. A site's remaining chunks can arrive after our wait ended.
      const upload = UPLOADING.has(tabId) || header(req.headers, "content-range") != null;
      const entry = {
        requestId: params.requestId,
        method: req.method || "GET",
        url: upload ? new URL(req.url).origin : String(req.url || "").slice(0, 500),
        postDataPreview: !upload && req.postData ? String(req.postData).slice(0, 400) : null,
        status: null,
        mimeType: null,
        at: Date.now(),
      };
      info.networkLog.push(entry);
      if (info.networkLog.length > 50) info.networkLog.shift();
    }
  } else if (method === "Network.responseReceived" && params && info) {
    const entry = info.networkLog.findLast(item => item.requestId === params.requestId);
    if (entry && params.response) {
      entry.status = params.response.status;
      entry.mimeType = params.response.mimeType || null;
    }
  }
});

chrome.debugger.onDetach.addListener((source, reason) => {
  const tabId = source.tabId;
  if (tabId == null) return;
  const info = ATTACHED.get(tabId);
  if (info) invalidateControl(info);
  ATTACHED.delete(tabId);
  rejectWaiters(SCREECAST_WAITERS, tabId, new Error(`Debugger detached (${reason})`));
  rejectWaiters(FILE_CHOOSER_WAITERS, tabId, new Error(`Debugger detached (${reason})`));
  if (onDetachCallback) onDetachCallback(tabId, reason);
});

function rejectWaiters(map, tabId, err) {
  const list = map.get(tabId);
  if (!list) return;
  map.delete(tabId);
  for (const w of list) {
    clearTimeout(w.timer);
    w.reject(err);
  }
}

export function isAttached(tabId) {
  return ATTACHED.has(tabId);
}

export function attachedTabIds() {
  return Array.from(ATTACHED.keys());
}

// A trusted event can come from either a person or CDP. Match just the press we
// sent, not every click and key during a transaction. Never store typed text.
export function userActed(tabId, kind, at) {
  const info = ATTACHED.get(tabId);
  if (!info) return false;
  const match = info.presses.findIndex(p => p.kind === kind && Math.abs(p.at - at) < 1);
  if (match !== -1) {
    info.presses.splice(match, 1);
    return false;
  }
  invalidateControl(info);
  return true;
}

function invalidateControl(info) {
  info.yielded = Symbol();
  info.control.abort(new DOMException("Tab control changed. Read the tab before continuing.", "AbortError"));
  info.control = new AbortController();
  info.cancelUpload?.();
  info.downloads.cancel();
}

export function hasControl(tabId) {
  const info = ATTACHED.get(tabId);
  return !!info && !info.yielded;
}

export function checkControl(tabId, connection = ATTACHED.get(tabId)?.control) {
  if (!hasControl(tabId) || connection !== ATTACHED.get(tabId)?.control) {
    throw new DOMException("Tab control changed. Read the tab before continuing.", "AbortError");
  }
}

export async function cdp(tabId, method, params = {}, timeoutMs = 10_000) {
  const info = ATTACHED.get(tabId);
  const click = method === "Input.dispatchMouseEvent" && params.type === "mousePressed";
  const key = method === "Input.dispatchKeyEvent" && ["keyDown", "rawKeyDown"].includes(params.type);
  if ((method === "Input.dispatchMouseEvent" && params.type !== "mouseReleased") || key || ["Input.insertText", "DOM.focus", "DOM.setFileInputFiles", "Page.navigate"].includes(method)) {
    checkControl(tabId);
  }
  const wheel = method === "Input.dispatchMouseEvent" && params.type === "mouseWheel";
  // Separate same-millisecond physical input from our own. Timestamp the
  // whole gesture consistently so drag and key durations stay unchanged.
  if (method === "Input.dispatchMouseEvent" || method === "Input.dispatchKeyEvent") {
    params = { ...params, timestamp: (Date.now() - 32) / 1000 };
  }
  if (click || key || wheel) {
    const at = params.timestamp * 1000;
    info.presses.push({ kind: click ? "click" : wheel ? "wheel" : "key", at });
    if (info.presses.length > 32) info.presses.shift();
  }
  let timer;
  try {
    return await Promise.race([
      chrome.debugger.sendCommand({ tabId }, method, params),
      new Promise((_, reject) => {
        timer = setTimeout(() => reject(new DOMException("Browser operation timed out. Check the tab before repeating it.", "TimeoutError")), timeoutMs);
      }),
    ]);
  } finally {
    clearTimeout(timer);
  }
}

export async function ensureAttached(tabId) {
  if (ATTACHED.has(tabId)) return ATTACHED.get(tabId);
  try {
    await chrome.debugger.attach({ tabId }, "1.3");
  } catch (err) {
    const msg = String(err?.message || err);
    if (!msg.includes("Another debugger is already attached")) {
      throw err;
    }
  }
  const info = { downloads: new Downloads(), worlds: new Map(), presses: [], control: new AbortController(), yielded: null, liveStream: false, lastDialog: null, overlayInjected: false, networkLog: [] };
  ATTACHED.set(tabId, info);

  await Promise.allSettled([
    cdp(tabId, "Page.enable", {}, 4000),
    cdp(tabId, "DOM.enable", {}, 4000),
    cdp(tabId, "Accessibility.enable", {}, 4000),
    cdp(tabId, "Runtime.enable", {}, 4000),
    cdp(tabId, "Network.enable", { maxPostDataSize: 4096 }, 3000),
    cdp(tabId, "Emulation.setFocusEmulationEnabled", { enabled: true }, 4000),
    cdp(tabId, "Page.setWebLifecycleState", { state: "active" }, 3000),
    cdp(tabId, "Target.setAutoAttach", { autoAttach: true, waitForDebuggerOnStart: false, flatten: true }, 3000),
  ]);
  return info;
}

// Chrome can activate the tab before a beforeunload dialog reaches the debugger.
// Inspect registered listeners without calling page handlers or discarding edits.
// A page without sticky activation cannot show that dialog.
export async function checkDeparture(tabId, connection) {
  checkControl(tabId, connection);
  const worlds = [...ATTACHED.get(tabId).worlds.values()];
  if (!worlds.length) worlds.push(undefined);
  await Promise.all(worlds.map(world => checkPage(tabId, world)));
  checkControl(tabId, connection);
}

async function checkPage(tabId, uniqueContextId) {
  const { result, exceptionDetails } = await cdp(tabId, "Runtime.evaluate", {
    uniqueContextId,
    expression: "navigator.userActivation?.hasBeenActive === false ? null : window",
  });
  if (exceptionDetails || (!result?.objectId && result?.subtype !== "null")) {
    throw new Error("Could not check the page for unsaved work. Leave the tab open.");
  }
  if (result.objectId) {
    try {
      const { listeners } = await cdp(tabId, "DOMDebugger.getEventListeners", { objectId: result.objectId });
      if (listeners.some(listener => listener.type === "beforeunload")) {
        throw new DOMException(
          "This page may have unsaved changes. Leave it open or save the work on the page first.",
          "UnsavedChangesError"
        );
      }
    } finally {
      await releaseObject(tabId, result.objectId);
    }
  }
}

export async function closeTab(tabId, connection) {
  const info = await ensureAttached(tabId);
  const expected = connection ?? info.control;
  await checkDeparture(tabId, expected);
  // Keep observing owner input until the removal itself. Chrome detaches on close.
  checkControl(tabId, expected);
  await chrome.tabs.remove(tabId);
}

export async function detach(tabId) {
  const info = ATTACHED.get(tabId);
  if (!info) return;
  invalidateControl(info);
  if (info.liveStream) {
    info.liveStream = false;
    await cdp(tabId, "Page.stopScreencast", {}, 2000).catch(() => {});
  }
  ATTACHED.delete(tabId);
  await chrome.debugger.detach({ tabId }).catch(() => {});
}

export async function detachAll() {
  const ids = Array.from(ATTACHED.keys());
  await Promise.allSettled(ids.map((id) => detach(id)));
}

// The mini player is 220 points wide. Keep Retina detail without decoding
// oversized video frames on the main thread. Agent screenshots are separate.
export async function startLiveStream(tabId, { maxWidth = 440, maxHeight = 640, quality = 55 } = {}) {
  const info = await ensureAttached(tabId);
  if (info.liveStream) return;
  info.liveStream = true;
  try {
    await cdp(tabId, "Page.startScreencast", { format: "jpeg", quality, maxWidth, maxHeight, everyNthFrame: 2 });
  } catch (error) {
    info.liveStream = false;
    throw error;
  }
}

export async function stopLiveStream(tabId) {
  const info = ATTACHED.get(tabId);
  if (!info || !info.liveStream) return;
  info.liveStream = false;
  await cdp(tabId, "Page.stopScreencast", {}, 2000).catch(() => {});
}

export async function captureScreenshot(tabId, { quality = 80, region } = {}) {
  const info = await ensureAttached(tabId);
  if (region != null) {
    const [x, y, width, height] = region;
    const { cssVisualViewport: vp } = await cdp(tabId, "Page.getLayoutMetrics");
    if (region.length !== 4 || !region.every(Number.isSafeInteger) || x < 0 || y < 0 ||
        width <= 0 || height <= 0 || x + width > vp.clientWidth || y + height > vp.clientHeight) {
      throw new Error("Choose a rectangle inside the visible viewport.");
    }
    // A cropped request must never silently return the entire page.
    const { data } = await cdp(tabId, "Page.captureScreenshot", {
      format: "jpeg", quality, fromSurface: true, optimizeForSpeed: true,
      clip: { x: vp.pageX + x, y: vp.pageY + y, width, height, scale: 1 },
    });
    return { jpegBase64: data, width, height, region };
  }
  await cdp(tabId, "Emulation.setFocusEmulationEnabled", { enabled: true }, 2000).catch(() => {});
  try {
    const res = await cdp(
      tabId,
      "Page.captureScreenshot",
      { format: "jpeg", quality, fromSurface: true, optimizeForSpeed: true },
      2500
    );
    if (res?.data) {
      const metrics = await cdp(tabId, "Page.getLayoutMetrics", {}, 2000).catch(() => null);
      const vp = metrics?.cssVisualViewport || metrics?.layoutViewport || {};
      return {
        jpegBase64: res.data,
        width: Math.round(vp.clientWidth || 1280),
        height: Math.round(vp.clientHeight || 800),
        method: "captureScreenshot",
      };
    }
  } catch {
    // Fall through to screencast fallback for occluded background tabs.
  }

  const alreadyStreaming = info.liveStream;
  const framePromise = new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      const list = SCREECAST_WAITERS.get(tabId) || [];
      SCREECAST_WAITERS.set(
        tabId,
        list.filter((w) => w.timer !== timer)
      );
      reject(new Error("Background tab did not produce a screencast frame in time."));
    }, 3500);
    const list = SCREECAST_WAITERS.get(tabId) || [];
    list.push({ resolve, reject, timer });
    SCREECAST_WAITERS.set(tabId, list);
  });

  if (!alreadyStreaming) {
    await cdp(tabId, "Page.startScreencast", { format: "jpeg", quality, everyNthFrame: 1 }, 3000);
  }
  try {
    const frame = await framePromise;
    return {
      jpegBase64: frame.data,
      width: Math.round(frame.metadata?.deviceWidth || 1280),
      height: Math.round(frame.metadata?.deviceHeight || 800),
      method: "screencastFallback",
    };
  } finally {
    if (!alreadyStreaming && !info.liveStream) {
      await cdp(tabId, "Page.stopScreencast", {}, 2000).catch(() => {});
    }
  }
}

export async function ensureOverlay(tabId) {
  const info = ATTACHED.get(tabId);
  if (!info || info.overlayInjected) return;
  await chrome.scripting
    .executeScript({ target: { tabId }, injectImmediately: true, files: ["cursor.js"] })
    .then(() => {
      if (info && ATTACHED.get(tabId) === info) info.overlayInjected = true;
    })
    .catch(() => {});
}

export function moveCursorAsync(tabId, x, y, nameTag, clickPulse = false) {
  ensureOverlay(tabId)
    .then(() =>
      chrome.scripting.executeScript({
        target: { tabId },
        func: (px, py, tag, pulse) => globalThis.__frontDeskOverlay?.moveTo(px, py, tag, pulse),
        args: [x, y, nameTag || "Front Desk", clickPulse],
      })
    )
    .catch(() => {});
}

export async function moveCursor(tabId, x, y, nameTag, clickPulse = false) {
  moveCursorAsync(tabId, x, y, nameTag, clickPulse);
}

export async function hideOverlay(tabId) {
  const info = ATTACHED.get(tabId);
  if (info) info.overlayInjected = false;
  await chrome.scripting
    .executeScript({
      target: { tabId },
      func: () => globalThis.__frontDeskOverlay?.hide(),
    })
    .catch(() => {});
}

export async function resolveNodeCenter(tabId, backendNodeId) {
  await cdp(tabId, "DOM.scrollIntoViewIfNeeded", { backendNodeId }, 2500).catch(() => {});
  try {
    const quadsRes = await cdp(tabId, "DOM.getContentQuads", { backendNodeId }, 2500);
    const quad = quadsRes?.quads?.[0];
    if (Array.isArray(quad) && quad.length >= 8) {
      const x = (quad[0] + quad[2] + quad[4] + quad[6]) / 4;
      const y = (quad[1] + quad[3] + quad[5] + quad[7]) / 4;
      return { x, y };
    }
  } catch {}
  const box = await cdp(tabId, "DOM.getBoxModel", { backendNodeId }, 2500);
  const quad = box?.model?.content || box?.model?.border;
  if (Array.isArray(quad) && quad.length >= 8) {
    return {
      x: (quad[0] + quad[2] + quad[4] + quad[6]) / 4,
      y: (quad[1] + quad[3] + quad[5] + quad[7]) / 4,
    };
  }
  throw new Error(`Element ${backendNodeId} has no visible geometry on screen.`);
}

export function modifierBitmask(modifiers = []) {
  let mask = 0;
  for (const m of modifiers) {
    const k = String(m).toLowerCase();
    if (k === "alt" || k === "option") mask |= 1;
    else if (k === "ctrl" || k === "control") mask |= 2;
    else if (k === "super" || k === "cmd" || k === "command" || k === "meta") mask |= 4;
    else if (k === "shift") mask |= 8;
  }
  return mask;
}

// A remote handle pins the node and can retain a detached document. Only the
// numeric backend ID survives the operation, including when page code throws.
export async function withNode(tabId, backendNodeId, action) {
  const { object } = await cdp(tabId, "DOM.resolveNode", { backendNodeId });
  if (!object?.objectId) throw new Error("The control moved. Read the tab.");
  try {
    return await action(object.objectId);
  } finally {
    await releaseObject(tabId, object.objectId);
  }
}

export async function releaseObject(tabId, objectId) {
  // A navigation may already have destroyed the execution context.
  await cdp(tabId, "Runtime.releaseObject", { objectId }).catch(() => {});
}

// Resolve the original node again after hover. A menu or modal may now own the
// click point, even if the requested element is still in the accessibility tree.
async function verifyHit(tabId, backendNodeId, point) {
  return withNode(tabId, backendNodeId, async objectId => {
    const { result } = await cdp(tabId, "Runtime.callFunctionOn", {
      objectId,
      functionDeclaration: `function(x, y) {
        const el = this.nodeType === 1 ? this : this.parentElement;
        if (!el?.isConnected || el.matches(':disabled, [aria-disabled=true]')) return false;
        const hit = el.getRootNode().elementFromPoint(x, y);
        if (!hit) return false;
        if (hit.closest("label")?.control === el) return true;
        const nested = hit.closest('button, a[href], input, select, [role="button"]');
        return el.contains(hit) && (!nested || nested === el || !el.contains(nested));
      }`,
      arguments: [{value: point.x}, {value: point.y}], returnByValue: true,
    });
    if (result?.value !== true) throw new Error("The control moved, is disabled or is covered. Read the tab.");
  });
}

export async function selectOption(tabId, backendNodeId, value, control) {
  if (typeof value !== "string") throw new Error("Specify an exact option label or value.");
  return withNode(tabId, backendNodeId, async objectId => {
    checkControl(tabId, control);
    const { result } = await cdp(tabId, "Runtime.callFunctionOn", {
      objectId,
      functionDeclaration: `function(value) {
        if (!(this instanceof HTMLSelectElement) || !this.isConnected || this.multiple || this.matches(":disabled")) return false;
        const options = Array.from(this.options).filter(o => o.label === value || o.value === value);
        if (options.length !== 1 || options[0].matches(":disabled")) return false;
        const option = options[0];
        if (option.selected) return true;
        this.selectedIndex = option.index;
        this.dispatchEvent(new Event("input", {bubbles:true}));
        this.dispatchEvent(new Event("change", {bubbles:true}));
        return this.isConnected && option.selected && this.selectedOptions[0] === option;
      }`,
      arguments: [{ value }], returnByValue: true,
    });
    if (result?.value !== true) throw new Error("Could not confirm a unique enabled option. Check the dropdown.");
  });
}

export async function click(tabId, { backendNodeId, x, y, button = "left", count = 1, modifiers = [], nameTag }) {
  await ensureAttached(tabId);
  let pt = { x, y };
  if (backendNodeId != null) {
    pt = await resolveNodeCenter(tabId, backendNodeId);
  }
  if (typeof pt.x !== "number" || typeof pt.y !== "number") {
    throw new Error("click requires either backendNodeId or x,y coordinates.");
  }
  const modMask = modifierBitmask(modifiers);
  await moveCursor(tabId, pt.x, pt.y, nameTag, true);
  await cdp(tabId, "Input.dispatchMouseEvent", {
    type: "mouseMoved",
    x: pt.x,
    y: pt.y,
    modifiers: modMask,
  });
  for (let i = 1; i <= count; i++) {
    if (backendNodeId != null) await verifyHit(tabId, backendNodeId, pt);
    await cdp(tabId, "Input.dispatchMouseEvent", {
      type: "mousePressed",
      x: pt.x,
      y: pt.y,
      button,
      clickCount: i,
      modifiers: modMask,
    });
    await cdp(tabId, "Input.dispatchMouseEvent", {
      type: "mouseReleased",
      x: pt.x,
      y: pt.y,
      button,
      clickCount: i,
      modifiers: modMask,
    });
  }
  return { x: pt.x, y: pt.y };
}

export async function setValue(tabId, { backendNodeId, text, nameTag }) {
  await ensureAttached(tabId);
  const pt = await resolveNodeCenter(tabId, backendNodeId).catch(() => null);
  if (pt) await moveCursor(tabId, pt.x, pt.y, nameTag, false);
  await cdp(tabId, "DOM.focus", { backendNodeId }, 2500);
  // Select all & clear using JS on the resolved element so controlled inputs (React/Vue) stay in sync.
  return withNode(tabId, backendNodeId, async objectId => {
    checkControl(tabId);
    await cdp(tabId, "Runtime.callFunctionOn", {
      objectId,
      functionDeclaration: `function(val) {
        if (!this.isConnected || this.matches(":disabled, [readonly]")) throw Error();
        if (this instanceof HTMLInputElement || this instanceof HTMLTextAreaElement) {
          const proto = this instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
          const desc = Object.getOwnPropertyDescriptor(proto, 'value');
          if (desc && desc.set) desc.set.call(this, val);
          else this.value = val;
          this.dispatchEvent(new Event('input', { bubbles: true }));
          this.dispatchEvent(new Event('change', { bubbles: true }));
          return true;
        }
        if (this.isContentEditable) {
          if (!val) {
            this.textContent = '';
            this.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'deleteContentBackward' }));
            return true;
          }
          const range = this.ownerDocument.createRange();
          range.selectNodeContents(this);
          const selection = this.ownerDocument.getSelection();
          selection.removeAllRanges();
          selection.addRange(range);
          return false;
        }
        throw Error();
      }`,
      arguments: [{ value: text }],
      returnByValue: true,
    }).then(async (res) => {
      if (res?.exceptionDetails) throw new Error("The control rejected the edit. Read the tab.");
      if (res?.result?.value === false && text) {
        await cdp(tabId, "Input.insertText", { text });
      }
    });
  });
}

export async function insertText(tabId, text) {
  await ensureAttached(tabId);
  await cdp(tabId, "Input.insertText", { text });
}

const KEY_DEFS = {
  return: { key: "Enter", code: "Enter", keyCode: 13, text: "\r" },
  enter: { key: "Enter", code: "Enter", keyCode: 13, text: "\r" },
  tab: { key: "Tab", code: "Tab", keyCode: 9 },
  escape: { key: "Escape", code: "Escape", keyCode: 27 },
  esc: { key: "Escape", code: "Escape", keyCode: 27 },
  backspace: { key: "Backspace", code: "Backspace", keyCode: 8 },
  delete: { key: "Delete", code: "Delete", keyCode: 46 },
  forward_delete: { key: "Delete", code: "Delete", keyCode: 46 },
  space: { key: " ", code: "Space", keyCode: 32, text: " " },
  up: { key: "ArrowUp", code: "ArrowUp", keyCode: 38 },
  down: { key: "ArrowDown", code: "ArrowDown", keyCode: 40 },
  left: { key: "ArrowLeft", code: "ArrowLeft", keyCode: 37 },
  right: { key: "ArrowRight", code: "ArrowRight", keyCode: 39 },
  home: { key: "Home", code: "Home", keyCode: 36 },
  end: { key: "End", code: "End", keyCode: 35 },
  pageup: { key: "PageUp", code: "PageUp", keyCode: 33 },
  page_up: { key: "PageUp", code: "PageUp", keyCode: 33 },
  pagedown: { key: "PageDown", code: "PageDown", keyCode: 34 },
  page_down: { key: "PageDown", code: "PageDown", keyCode: 34 },
};

export async function pressKeys(tabId, chords) {
  await ensureAttached(tabId);
  for (const chord of chords) {
    const modMask = modifierBitmask(chord.modifiers || []);
    const rawKey = String(chord.key || "");
    const lower = rawKey.toLowerCase();
    let def = KEY_DEFS[lower];
    if (!def) {
      if (/^f([1-9]|1[0-2])$/.test(lower)) {
        const num = Number(lower.slice(1));
        def = { key: `F${num}`, code: `F${num}`, keyCode: 111 + num };
      } else if (rawKey.length === 1) {
        const ch = (modMask & 8) ? rawKey.toUpperCase() : rawKey;
        const upper = rawKey.toUpperCase();
        const code = /^[A-Z]$/.test(upper) ? `Key${upper}` : /^[0-9]$/.test(upper) ? `Digit${upper}` : "";
        def = {
          key: ch,
          code,
          keyCode: upper.charCodeAt(0),
          text: (modMask & 6) === 0 ? ch : undefined,
        };
      } else {
        def = { key: rawKey, code: rawKey, keyCode: 0 };
      }
    }
    await cdp(tabId, "Input.dispatchKeyEvent", {
      type: def.text ? "keyDown" : "rawKeyDown",
      key: def.key,
      code: def.code,
      windowsVirtualKeyCode: def.keyCode,
      nativeVirtualKeyCode: def.keyCode,
      modifiers: modMask,
      ...(def.text ? { text: def.text, unmodifiedText: def.text } : {}),
    });
    await cdp(tabId, "Input.dispatchKeyEvent", {
      type: "keyUp",
      key: def.key,
      code: def.code,
      windowsVirtualKeyCode: def.keyCode,
      nativeVirtualKeyCode: def.keyCode,
      modifiers: modMask,
    });
  }
}

export async function hover(tabId, { backendNodeId, x, y, nameTag }) {
  const { control } = await ensureAttached(tabId);
  const point = backendNodeId == null ? { x, y } : await resolveNodeCenter(tabId, backendNodeId);
  checkControl(tabId, control);
  await moveCursor(tabId, point.x, point.y, nameTag);
  await cdp(tabId, "Input.dispatchMouseEvent", { type: "mouseMoved", ...point });
}

export async function scroll(tabId, { backendNodeId, x, y, direction = "down", pages = 1, nameTag }) {
  await ensureAttached(tabId);
  let pt = { x: x ?? 640, y: y ?? 400 };
  if (backendNodeId != null) {
    pt = await resolveNodeCenter(tabId, backendNodeId);
  }
  await moveCursor(tabId, pt.x, pt.y, nameTag, false);
  const step = 480 * Math.max(1, pages);
  const deltaX = direction === "right" ? step : direction === "left" ? -step : 0;
  const deltaY = direction === "down" ? step : direction === "up" ? -step : 0;
  await cdp(tabId, "Input.dispatchMouseEvent", {
    type: "mouseWheel",
    x: pt.x,
    y: pt.y,
    deltaX,
    deltaY,
  });
}

export async function drag(tabId, {
  fromX, fromY, toX, toY, path, modifiers = [], holdMs = 0, nameTag, deadlineAt,
}) {
  const points = path === undefined ? Array.from({ length: 9 }, (_, i) => [
    fromX + (toX - fromX) * i / 8, fromY + (toY - fromY) * i / 8,
  ]) : path;
  const validPoint = p => Array.isArray(p) && p.length === 2 && p.every(n => Number.isFinite(n) && n >= 0);
  if (!Array.isArray(points) || points.length < 2 || points.length > 128 || !points.every(validPoint)) {
    throw new Error("Use 2 to 128 nonnegative [x,y] points for a drag path.");
  }
  if (!Array.isArray(modifiers) || !modifiers.every(m => typeof m === "string" && modifierBitmask([m]))) {
    throw new Error("Drag modifiers must be an array of Shift, Option, Control or Command.");
  }
  if (!Number.isSafeInteger(holdMs) || holdMs < 0 || holdMs > 2000) {
    throw new Error("Use a whole number from 0 to 2000 milliseconds for holdMs.");
  }
  const mask = modifierBitmask(modifiers);
  const { control } = await ensureAttached(tabId);
  let [x, y] = points[0];
  const send = (type, params = {}) => cdp(tabId, "Input.dispatchMouseEvent", { type, x, y, modifiers: mask, ...params });
  const check = (reserve = 0) => {
    checkControl(tabId, control);
    if (deadlineAt != null && Date.now() + reserve >= deadlineAt) {
      throw new DOMException("Drag reached its time limit. Check the tab before continuing.", "TimeoutError");
    }
  };
  check(holdMs);
  await moveCursor(tabId, x, y, nameTag);
  await send("mouseMoved");
  // Chromium requires both the changed button and the held-button mask for
  // pointer capture and HTML dragstart. A sequence of ordinary moves only hovers.
  check(holdMs);
  await send("mousePressed", { button: "left", buttons: 1, clickCount: 1 });
  try {
    if (holdMs) await new Promise(resolve => setTimeout(resolve, holdMs));
    for (const point of points.slice(1)) {
      check();
      [x, y] = point;
      await send("mouseMoved", { button: "left", buttons: 1 });
    }
    await moveCursor(tabId, x, y, nameTag);
  } finally {
    // Never release over the requested destination after an interrupted path.
    if (ATTACHED.get(tabId)?.control === control) {
      await send("mouseReleased", { button: "left", buttons: 0, clickCount: 1 });
    }
  }
}

// Chrome can report success even when the form replaces a selection. Verify
// every backing path in order, then recheck identity before the next action.
async function verifySelection(tabId, watch, params, control, writes) {
  const { files, timeoutMs, deadlineAt } = params;
  const now = Date.now();
  const limit = Math.min(deadlineAt ?? Infinity, now + (timeoutMs ?? 50000));
  const until = Math.min(limit, now + (timeoutMs ?? 4000));
  const { result } = await cdp(tabId, "Runtime.callFunctionOn", {
    ...watch, functionDeclaration: "function(count) { return this.files(count); }",
    arguments: [{ value: files.length }],
  });
  if (!result?.objectId) return false;
  const props = await cdp(tabId, "Runtime.getProperties", {
    objectId: result.objectId, ownProperties: true,
  });
  const handles = new Map(props.result.map(p => [p.name, p.value?.objectId]));
  for (const [index, path] of files.entries()) {
    checkControl(tabId, control);
    const file = handles.get(String(index));
    if (!file) return false;
    const info = await cdp(tabId, "DOM.getFileInfo", { objectId: file });
    if (info.path !== path) return false;
  }
  // Wait for the write first. An HTTP failure should stop immediately even
  // when the form never renders an error, and optimistic text may disappear.
  const bytes = props.result.find(p => p.name === "bytes")?.value?.value;
  if (writes && (!Number.isSafeInteger(bytes) || !(await writes.confirmed(bytes, until, limit)))) return false;
  checkControl(tabId, control);
  const ms = writes ? Math.max(0, writes.deadline(until, limit) - Date.now()) : 0;
  const check = await cdp(tabId, "Runtime.callFunctionOn", {
    ...watch, functionDeclaration: "function(files, ms) { return this.confirm(files, ms); }",
    arguments: [{ objectId: result.objectId }, { value: ms }],
    awaitPromise: true, returnByValue: true,
  }, ms + 1000);
  const value = check.result?.value;
  if (!writes) return value === true;
  return Date.now() <= writes.deadline(until, limit) && typeof value === "string" && writes.result(bytes) === true && value;
}

async function assignFiles(tabId, backendNodeId, params, mode, control, settle) {
  const { files, receipt, deadlineAt } = params;
  const objectGroup = crypto.randomUUID();
  checkControl(tabId, control);
  const info = ATTACHED.get(tabId);
  let dispose;
  try {
    const { result, exceptionDetails } = await withNode(tabId, backendNodeId, objectId =>
      cdp(tabId, "Runtime.callFunctionOn", {
        objectId, objectGroup, functionDeclaration: observeUpload.toString(),
        arguments: [{ value: receipt ?? null }],
      }));
    if (exceptionDetails || !result?.objectId) {
      throw new Error("Check the file input and use a unique receipt selector. No file was assigned.");
    }
    const watch = { objectId: result.objectId, objectGroup };
    if (receipt) {
      dispose = () => cdp(tabId, "Runtime.callFunctionOn", {
        ...watch, functionDeclaration: "function() { this.dispose(); }",
      }).catch(() => {});
      // A sibling iframe can make a same-size write during the assignment.
      // Chrome reports the owning frame on the document element, not the input.
      const root = await cdp(tabId, "Runtime.callFunctionOn", {
        ...watch, functionDeclaration: "function() { return this.root; }",
      });
      const { node } = await cdp(tabId, "DOM.describeNode", { objectId: root.result.objectId });
      if (!node.frameId) throw new Error("Could not identify the form's frame. No file was assigned.");
      info.writes = new UploadWrites(files.length === 1, node.frameId);
      info.cancelUpload = () => {
        info.writes.cancel();
        dispose();
      };
    }
    checkControl(tabId, control);
    if (deadlineAt != null && Date.now() >= deadlineAt) throw new DOMException("Upload expired.", "TimeoutError");
    try {
      await cdp(tabId, "DOM.setFileInputFiles", { backendNodeId, files }, 5000);
      await settle();
      const verified = await verifySelection(tabId, watch, params, control, info.writes);
      checkControl(tabId, control);
      if (!verified) throw new Error("Unconfirmed");
      return { uploaded: files.length, mode, verified: true, receipt: receipt ? verified : undefined };
    } catch {
      if (info.yielded) {
        throw new DOMException("Tab control changed during upload. Leave the form alone. Do not repeat the upload.", "AbortError");
      }
      const missing = receipt ? "the selected files and a new receipt" : "the selected files";
      throw new DOMException(
        `Chrome could not confirm ${missing}. Check the form before continuing. Do not repeat the upload.`,
        receipt ? "UploadReceiptUnconfirmedError" : "UploadUnconfirmedError"
      );
    }
  } finally {
    if (dispose) {
      delete info.writes;
      delete info.cancelUpload;
      await dispose();
    }
    await cdp(tabId, "Runtime.releaseObjectGroup", { objectGroup }).catch(() => {});
  }
}

export async function uploadFiles(tabId, params, settle) {
  if (!Array.isArray(params.files) || !params.files.length) throw new Error("Choose at least one file.");
  // Chrome delivers chooser events by tab, without the ID of the click.
  if (UPLOADING.has(tabId)) throw new Error("Another upload is in progress in this tab. Check the form.");
  UPLOADING.add(tabId);
  try {
    return await selectFiles(tabId, params, settle);
  } finally {
    UPLOADING.delete(tabId);
  }
}

async function selectFiles(tabId, params, settle) {
  const { backendNodeId, x, y, nameTag } = params;
  const { control } = await ensureAttached(tabId);
  // Check if target is already an <input type="file"> for direct assignment.
  if (backendNodeId != null) {
    const desc = await cdp(tabId, "DOM.describeNode", { backendNodeId }, 2500);
    const attrs = desc?.node?.attributes || [];
    const isFileInput =
      desc?.node?.nodeName?.toLowerCase() === "input" &&
      attrs.some((a, i) => i % 2 === 0 && a === "type" && attrs[i + 1]?.toLowerCase() === "file");
    if (isFileInput) {
      return assignFiles(tabId, backendNodeId, params, "direct", control, settle);
    }
  }

  checkControl(tabId, control);
  let timer;
  try {
    await cdp(tabId, "Page.setInterceptFileChooserDialog", { enabled: true }, 3000);
    checkControl(tabId, control);
    const chooserPromise = new Promise((resolve, reject) => {
      timer = setTimeout(() => {
        reject(new Error("Clicking the target did not open a file chooser within 5 seconds."));
      }, 5000);
      FILE_CHOOSER_WAITERS.set(tabId, [{ resolve, reject, timer }]);
    });
    const [, chooser] = await Promise.all([click(tabId, { backendNodeId, x, y, nameTag }), chooserPromise]);
    if (!chooser?.backendNodeId) {
      throw new Error("Chrome file chooser did not expose a target file input.");
    }
    return await assignFiles(tabId, chooser.backendNodeId, params, "chooser", control, settle);
  } finally {
    clearTimeout(timer);
    FILE_CHOOSER_WAITERS.delete(tabId);
    await cdp(tabId, "Page.setInterceptFileChooserDialog", { enabled: false }, 2000).catch(() => {});
  }
}

export async function evalJS(tabId, expression, timeoutMs = 10_000) {
  await ensureAttached(tabId);
  const res = await cdp(
    tabId,
    "Runtime.evaluate",
    { expression, awaitPromise: true, returnByValue: true },
    Math.max(1, timeoutMs)
  );
  if (res?.exceptionDetails) {
    const text = res.exceptionDetails.exception?.description || res.exceptionDetails.text || "JavaScript error";
    throw new Error(text);
  }
  return res?.result?.value ?? null;
}

function parseGoogleWorkspace(urlStr) {
  try {
    const u = new URL(urlStr);
    if (u.host !== "docs.google.com") return null;
    const parts = u.pathname.split("/").filter(Boolean);
    const docType = parts[0];
    if (!["document", "spreadsheets", "presentation"].includes(docType)) return null;
    const dIdx = parts.indexOf("d", 1);
    const docId = dIdx >= 0 ? parts[dIdx + 1] : null;
    if (!docId || parts.at(-1) === "pub") return null;
    const formats = docType === "spreadsheets" ? ["xlsx", "csv", "pdf"] : docType === "document" ? ["md", "pdf"] : ["pdf"];
    return {
      docType,
      docId,
      exportURL: `https://docs.google.com/${docType}/d/${docId}/export?format=${formats[0]}`,
    };
  } catch {
    return null;
  }
}

const SKIP_ROLES = new Set([
  "none",
  "presentation",
  "InlineTextBox",
  "LineBreak",
  "generic",
  "LayoutTable",
  "LayoutTableRow",
  "LayoutTableCell",
]);

const INTERACTIVE_ROLES = new Set([
  "button",
  "link",
  "textbox",
  "searchbox",
  "combobox",
  "checkbox",
  "radio",
  "switch",
  "menuitem",
  "menuitemcheckbox",
  "menuitemradio",
  "tab",
  "option",
  "slider",
  "spinbutton",
  "treeitem",
  "gridcell",
  "columnheader",
  "rowheader",
]);

export async function readState(tabId, tabMeta, { compact = true, withBounds = false } = {}) {
  const info = await ensureAttached(tabId);
  const [axRes, snapRes] = await Promise.all([
    cdp(tabId, "Accessibility.getFullAXTree", { depth: 18 }, 8000),
    withBounds
      ? cdp(tabId, "DOMSnapshot.captureSnapshot", { computedStyles: [] }, 6000).catch(() => null)
      : Promise.resolve(null),
  ]);

  // Build backendDOMNodeId -> [x, y, w, h] map from DOMSnapshot layout bounds.
  const boundsByNode = new Map();
  if (snapRes?.documents) {
    for (const doc of snapRes.documents) {
      const nodeIds = doc.nodes?.backendNodeId || [];
      const layoutIdx = doc.layout?.nodeIndex || [];
      const bounds = doc.layout?.bounds || [];
      for (let i = 0; i < layoutIdx.length; i++) {
        const bId = nodeIds[layoutIdx[i]];
        const rect = bounds[i];
        if (bId && Array.isArray(rect) && rect.length >= 4 && rect[2] > 0 && rect[3] > 0) {
          boundsByNode.set(bId, [Math.round(rect[0]), Math.round(rect[1]), Math.round(rect[2]), Math.round(rect[3])]);
        }
      }
    }
  }

  const rawNodes = axRes?.nodes || [];
  const byAxId = new Map();
  for (const n of rawNodes) byAxId.set(n.nodeId, n);

  const elements = [];
  const emittedIds = new Set();
  const MAX_ELEMENTS = 450;

  function prop(node, name) {
    if (!node.properties) return undefined;
    for (const p of node.properties) {
      if (p.name === name) return p.value?.value;
    }
    return undefined;
  }

  function walk(nodeId, depth, parentBackend, parentTitle = "") {
    if (elements.length >= MAX_ELEMENTS) return;
    const node = byAxId.get(nodeId);
    if (!node) return;
    const role = String(node.role?.value || "");
    const name = String(node.name?.value || "").trim();
    const value = node.value?.value != null ? String(node.value.value) : "";
    const description = String(node.description?.value || "").trim();
    const backendId = node.backendDOMNodeId ?? null;
    const interactive = INTERACTIVE_ROLES.has(role);
    const editable = Boolean(prop(node, "editable")) || role === "textbox" || role === "searchbox" || role === "combobox";
    // Compact Affordance IR: drop redundant StaticText nodes that merely repeat their parent's label.
    const redundantStatic = compact && role === "StaticText" && name && parentTitle && name === parentTitle;
    const keep =
      !node.ignored &&
      !redundantStatic &&
      role &&
      !SKIP_ROLES.has(role) &&
      (interactive || editable || name.length > 0 || value.length > 0 || role === "heading" || role === "dialog" || role === "menu");

    let nextParent = parentBackend;
    let nextDepth = depth;
    let nextTitle = parentTitle;
    if (keep && backendId != null && !emittedIds.has(backendId)) {
      emittedIds.add(backendId);
      const states = [];
      if (prop(node, "focused")) states.push("focused");
      if (prop(node, "disabled")) states.push("disabled");
      if (prop(node, "selected")) states.push("selected");
      if (prop(node, "checked") === true || prop(node, "checked") === "true") states.push("checked");
      if (prop(node, "expanded") === true) states.push("expanded");
      if (prop(node, "expanded") === false) states.push("collapsed");
      if (prop(node, "required")) states.push("required");

      elements.push({
        backendNodeId: backendId,
        role,
        title: name.slice(0, 200),
        value: value.slice(0, 200),
        description: description.slice(0, 160),
        editable,
        states,
        bounds: boundsByNode.get(backendId) || null,
        depth,
        parentBackendNodeId: parentBackend,
      });
      nextParent = backendId;
      nextDepth = depth + 1;
      if (name) nextTitle = name;
    }
    for (const childId of node.childIds || []) {
      walk(childId, nextDepth, nextParent, nextTitle);
    }
  }

  if (rawNodes.length > 0) {
    walk(rawNodes[0].nodeId, 0, null);
  }

  const workspace = parseGoogleWorkspace(tabMeta.url || "");
  let selectedCell = null;
  if (workspace?.docType === "spreadsheets") {
    await ensureOverlay(tabId);
    const sel = await chrome.scripting
      .executeScript({
        target: { tabId },
        func: () => globalThis.__frontDeskOverlay?.readSelection(400) || null,
      })
      .then((r) => r?.[0]?.result?.selectedText || null)
      .catch(() => null);
    selectedCell = sel;
  }

  const dialog = info.lastDialog;
  info.lastDialog = null;

  return {
    tabId,
    title: tabMeta.title || "",
    url: tabMeta.url || "",
    elements,
    googleWorkspace: workspace,
    selectedCell,
    lastDialog: dialog,
  };
}
