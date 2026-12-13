// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

// Injected lazily into agent-controlled tabs only. Provides:
// 1. Fitts's Law curved-arc + velocity-tilt agent cursor wearing Front Desk's NameTag pill.
// 2. Subtle viewport border glow while an agent is actively working in this tab.
// 3. Trusted user-input listener so clicking or typing in an agent tab yields immediately.
// 4. Canvas/Google Sheets synthetic clipboard reader and WebMCP tool probe.
(() => {
  if (globalThis.__frontDeskOverlay) {
    globalThis.__frontDeskOverlay.arm();
    return;
  }
  let armed = true;

  const MOTION = {
    baseMs: 80,
    perBitMs: 70,
    targetPx: 24,
    minMs: 140,
    maxMs: 360,
    arc: 0.1,
    arcMaxPx: 30,
    elbow: { x: 0.6, y: 0.8 },
    overshoot: 0.03,
    overshootMaxPx: 4,
    mainEnds: 0.8,
    fixStarts: 0.66,
    steps: 16,
    leanDeg: 9,
    leanAtPxPerMs: 1.8,
  };

  const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));
  const smootherstep = (t) => (t <= 0 ? 0 : t >= 1 ? 1 : t * t * t * (10 - 15 * t + 6 * t * t));

  let host = null;
  let root = null;
  let cursorEl = null;
  let arrowEl = null;
  let tagTextEl = null;
  let borderEl = null;
  let rippleEl = null;
  let currentPos = { x: 48, y: 48 };
  let moveAnim = null;
  let leanAnim = null;

  function ensureUI() {
    if (host && host.isConnected) return;
    host = document.createElement("div");
    host.id = "front-desk-overlay-host";
    host.setAttribute("aria-hidden", "true");
    host.style.cssText =
      "position:fixed;inset:0;pointer-events:none;z-index:2147483647;contain:layout style;";
    root = host.attachShadow({ mode: "closed" });

    const style = document.createElement("style");
    style.textContent = `
      .fd-border {
        position: fixed;
        inset: 0;
        pointer-events: none;
        box-shadow: inset 0 0 0 2.5px rgba(140, 38, 76, 0.72), inset 0 0 22px rgba(140, 38, 76, 0.16);
        opacity: 0;
        transition: opacity 200ms ease;
      }
      .fd-border.on { opacity: 1; }
      .fd-cursor {
        position: fixed;
        top: 0;
        left: 0;
        pointer-events: none;
        transform: translate3d(48px, 48px, 0);
        opacity: 0;
        transition: opacity 160ms ease;
        will-change: transform;
      }
      .fd-cursor.on { opacity: 1; }
      .fd-arrow {
        display: block;
        width: 22px;
        height: 26px;
        transform-origin: 2px 2px;
        filter: drop-shadow(0 2px 4px rgba(28, 28, 28, 0.28));
      }
      .fd-tag {
        position: absolute;
        top: 18px;
        left: 14px;
        display: inline-flex;
        align-items: center;
        gap: 6px;
        padding: 3px 9px;
        border-radius: 6px;
        background: #1C1C1C;
        color: #FBFAF7;
        border: 1px solid rgba(251, 250, 247, 0.14);
        font: 600 11px/15px -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
        white-space: nowrap;
        box-shadow: 0 4px 12px rgba(28, 28, 28, 0.24);
      }
      .fd-dot {
        width: 6px;
        height: 6px;
        border-radius: 999px;
        background: #DD93A8;
      }
      .fd-ripple {
        position: fixed;
        top: 0;
        left: 0;
        width: 24px;
        height: 24px;
        margin: -12px 0 0 -12px;
        border-radius: 999px;
        border: 2px solid rgba(140, 38, 76, 0.9);
        background: rgba(140, 38, 76, 0.18);
        pointer-events: none;
        opacity: 0;
      }
    `;

    borderEl = document.createElement("div");
    borderEl.className = "fd-border";

    cursorEl = document.createElement("div");
    cursorEl.className = "fd-cursor";
    cursorEl.innerHTML = `
      <svg class="fd-arrow" viewBox="0 0 22 26" fill="none" xmlns="http://www.w3.org/2000/svg">
        <path d="M2 2L2 20.5L6.8 16.2L10.3 23.5L13.6 22L10.2 14.8L16.8 14.8L2 2Z"
              fill="#18181b" stroke="#ffffff" stroke-width="1.6" stroke-linejoin="round"/>
      </svg>
      <div class="fd-tag"><span class="fd-dot"></span><span class="fd-name">Front Desk</span></div>
    `;
    arrowEl = cursorEl.querySelector(".fd-arrow");
    tagTextEl = cursorEl.querySelector(".fd-name");

    rippleEl = document.createElement("div");
    rippleEl.className = "fd-ripple";

    root.append(style, borderEl, rippleEl, cursorEl);
    (document.documentElement || document.body).appendChild(host);
  }

  function planTrip(from, to) {
    const dx = to.x - from.x;
    const dy = to.y - from.y;
    const dist = Math.max(Math.hypot(dx, dy), 1e-6);
    const rawMs = MOTION.baseMs + MOTION.perBitMs * Math.log2(dist / MOTION.targetPx + 1);
    const durationMs = dist < 0.5 ? 0 : Math.round(clamp(rawMs, MOTION.minMs, MOTION.maxMs));
    const overshoot = Math.min(MOTION.overshoot * dist, MOTION.overshootMaxPx);
    const side = dx * MOTION.elbow.y - dy * MOTION.elbow.x > 0 ? -1 : 1;
    const arc = side * Math.min(MOTION.arc * dist, MOTION.arcMaxPx);
    const points = Array.from({ length: MOTION.steps + 1 }, (_, i) => {
      const s = i / MOTION.steps;
      const fix = overshoot * smootherstep((s - MOTION.fixStarts) / (1 - MOTION.fixStarts));
      const prog = ((dist + overshoot) * smootherstep(s / MOTION.mainEnds) - fix) / dist;
      const perp = (arc * Math.sin(Math.PI * clamp(prog, 0, 1))) / dist;
      return {
        x: from.x + dx * prog - dy * perp,
        y: from.y + dy * prog + dx * perp,
      };
    });
    return { durationMs, points };
  }

  function show(nameTag) {
    ensureUI();
    if (nameTag && tagTextEl) tagTextEl.textContent = nameTag;
    borderEl.classList.add("on");
    cursorEl.classList.add("on");
  }

  function hide() {
    armed = false;
    if (borderEl) borderEl.classList.remove("on");
    if (cursorEl) cursorEl.classList.remove("on");
  }

  function moveTo(x, y, nameTag, clickPulse = false) {
    show(nameTag);
    const target = { x, y };
    if (document.hidden || matchMedia("(prefers-reduced-motion: reduce)").matches) {
      currentPos = target;
      cursorEl.style.transform = `translate3d(${x.toFixed(1)}px, ${y.toFixed(1)}px, 0)`;
      return Promise.resolve();
    }
    const trip = planTrip(currentPos, target);
    currentPos = target;
    moveAnim?.cancel();
    leanAnim?.cancel();
    cursorEl.style.transform = `translate3d(${x.toFixed(1)}px, ${y.toFixed(1)}px, 0)`;
    if (trip.durationMs === 0) {
      if (clickPulse) pulse(x, y);
      return Promise.resolve();
    }
    const keyframes = trip.points.map((p) => ({
      transform: `translate3d(${p.x.toFixed(2)}px, ${p.y.toFixed(2)}px, 0)`,
    }));
    moveAnim = cursorEl.animate(keyframes, { duration: trip.durationMs, easing: "linear" });

    const lastIdx = trip.points.length - 1;
    const leanFrames = trip.points.map((_, i) => {
      const prev = trip.points[Math.max(i - 1, 0)];
      const next = trip.points[Math.min(i + 1, lastIdx)];
      const vel = i === 0 || i === lastIdx ? 0 : ((next.x - prev.x - (next.y - prev.y)) * Math.SQRT1_2 * lastIdx) / (2 * trip.durationMs);
      const deg = MOTION.leanDeg * Math.tanh(vel / MOTION.leanAtPxPerMs);
      return { transform: `rotate(${deg.toFixed(2)}deg)` };
    });
    leanAnim = arrowEl.animate(leanFrames, { duration: trip.durationMs, easing: "linear" });

    return new Promise((resolve) => {
      setTimeout(() => {
        if (clickPulse) pulse(x, y);
        resolve();
      }, Math.min(trip.durationMs, 260));
    });
  }

  function pulse(x, y) {
    if (!rippleEl) return;
    rippleEl.style.transform = `translate3d(${x.toFixed(1)}px, ${y.toFixed(1)}px, 0)`;
    rippleEl.animate(
      [
        { opacity: 0.95, transform: `translate3d(${x.toFixed(1)}px, ${y.toFixed(1)}px, 0) scale(0.4)` },
        { opacity: 0, transform: `translate3d(${x.toFixed(1)}px, ${y.toFixed(1)}px, 0) scale(1.65)` },
      ],
      { duration: 300, easing: "cubic-bezier(0.2, 0, 0, 1)" }
    );
  }

  // Trusted user interaction in this tab immediately notifies the extension so the agent yields.
  function notifyUserActed(kind, event) {
    if (!armed || !event.isTrusted) return;
    // CDP timestamps use wall time. The page's fixed timeOrigin drifts from
    // that clock during long sessions. Translate the event's age instead,
    // centering the millisecond bucket returned by Date.now().
    const at = Date.now() + 0.5 - (performance.now() - event.timeStamp);
    chrome.runtime.sendMessage({ type: "user_acted", kind, at }).catch(() => {});
  }
  window.addEventListener("wheel", e => notifyUserActed("wheel", e), { capture: true, passive: true });
  window.addEventListener("pointerdown", e => notifyUserActed("click", e), true);
  window.addEventListener("keydown", e => notifyUserActed("key", e), true);

  // Synthetic clipboard copy reader for canvas-backed apps like Google Sheets without touching OS clipboard.
  function readSelection(maxChars = 4000) {
    const activeEl = document.activeElement;
    let target = activeEl || document.body;
    if (activeEl instanceof HTMLIFrameElement) {
      try {
        target = activeEl.contentDocument?.activeElement || activeEl.contentDocument?.body || target;
      } catch {}
    }
    const win = target?.ownerDocument?.defaultView || window;
    if (typeof win.DataTransfer !== "function" || typeof win.ClipboardEvent !== "function") {
      return { selectedText: window.getSelection()?.toString().slice(0, maxChars) || null };
    }
    const dt = new win.DataTransfer();
    const ev = new win.ClipboardEvent("copy", { bubbles: true, cancelable: true, clipboardData: dt, composed: true });
    target.dispatchEvent(ev);
    const copied = dt.getData("text/plain");
    const fallback = window.getSelection()?.toString() || "";
    return { selectedText: (copied || fallback).slice(0, maxChars) || null };
  }

  // Probes page-declared WebMCP tools (navigator.modelContext) when supported by the site.
  async function listWebMCP() {
    const mc = navigator.modelContext;
    if (!mc) return { supported: false, tools: [] };
    try {
      const raw = typeof mc.getTools === "function" ? await mc.getTools() : Array.isArray(mc.tools) ? mc.tools : [];
      const tools = raw.map((t) => ({
        name: String(t.name || ""),
        description: String(t.description || ""),
        inputSchema: t.inputSchema ?? null,
      }));
      return { supported: true, tools };
    } catch (err) {
      return { supported: true, tools: [], error: String(err?.message || err) };
    }
  }

  async function callWebMCP(name, input) {
    const mc = navigator.modelContext;
    if (!mc) throw new Error("This page exposes no WebMCP tools.");
    if (typeof mc.callTool === "function") return await mc.callTool(name, input ?? {});
    if (typeof mc.executeTool === "function") return await mc.executeTool(name, input ?? {});
    const raw = typeof mc.getTools === "function" ? await mc.getTools() : Array.isArray(mc.tools) ? mc.tools : [];
    const found = raw.find((t) => t.name === name);
    if (!found || typeof found.execute !== "function") throw new Error(`WebMCP tool "${name}" was not found.`);
    return await found.execute(input ?? {});
  }

  globalThis.__frontDeskOverlay = {
    show,
    hide,
    moveTo,
    pulse,
    readSelection,
    listWebMCP,
    callWebMCP,
    arm() { armed = true; },
  };
})();
