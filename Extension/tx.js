// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

// Zero-wait reactive semantic transaction engine running directly inside Chrome.
// Turns multi-step UI workflows into one atomic RPC call with MutationObserver barriers
// (no fixed sleeps), semantic role/label/row targeting, compact Affordance IR extraction,
// and in-origin authenticated fetch() replay.

import * as cdp from "./cdp.js";

// Some editors test for the Open picker to decide whether to use the Save
// picker. Let the editor choose its own browser download path on first load.
// Never intercept file contents, choose a destination or accept a dialog.
export async function openForDownload(tabId, url) {
  const origin = new URL(url).origin;
  const { identifier } = await cdp.cdp(tabId, "Page.addScriptToEvaluateOnNewDocument", {
    source: `if (window === top && location.origin === ${JSON.stringify(origin)}) {
      delete window.showOpenFilePicker;
      delete window.showSaveFilePicker;
    }`,
  });
  try {
    const tab = await chrome.tabs.get(tabId);
    if (tab.active || tab.url !== "about:blank" || tab.pendingUrl) {
      throw new Error("The new tab changed before opening the export page.");
    }
    cdp.checkControl(tabId);
    return await navigate(tabId, url, 10_000);
  } finally {
    await cdp.cdp(tabId, "Page.removeScriptToEvaluateOnNewDocument", { identifier });
  }
}

// Page.navigate returns the loader of this navigation, including across HTTP redirects.
// A ready document from before the request must never authorize the next step.
export async function navigate(tabId, url, timeoutMs) {
  const until = Date.now() + timeoutMs;
  const { control } = await cdp.ensureAttached(tabId);
  await cdp.checkDeparture(tabId, control);
  const remaining = until - Date.now();
  if (remaining <= 0) throw new DOMException("No time left to navigate. Read the tab before continuing.", "TimeoutError");
  cdp.checkControl(tabId, control);
  const result = await cdp.cdp(tabId, "Page.navigate", { url }, remaining);
  if (result.errorText || result.isDownload) {
    throw new Error("Navigation did not open a page. Check the tab and downloads before continuing.");
  }
  return waitForInteractive(tabId, until - Date.now(), url, { loaderId: result.loaderId ?? null });
}

export async function navigateHistory(tabId, offset) {
  const { control } = await cdp.ensureAttached(tabId);
  await cdp.checkDeparture(tabId, control);
  if (offset === 0) {
    const { frameTree } = await cdp.cdp(tabId, "Page.getFrameTree");
    const previousLoader = frameTree.frame.loaderId;
    cdp.checkControl(tabId, control);
    await cdp.cdp(tabId, "Page.reload", { loaderId: previousLoader });
    return waitForInteractive(tabId, 10_000, "", { previousLoader });
  }
  const { entries, currentIndex } = await cdp.cdp(tabId, "Page.getNavigationHistory");
  const entry = entries[currentIndex + offset];
  if (!entry) throw new Error("There is no page in that direction.");
  cdp.checkControl(tabId, control);
  await cdp.cdp(tabId, "Page.navigateToHistoryEntry", { entryId: entry.id });
  return waitForInteractive(tabId, 8000, entry.url, { historyId: entry.id });
}

export async function waitForInteractive(tabId, timeoutMs = 8000, expectedUrl = "", { loaderId, previousLoader, historyId } = {}) {
  const until = Date.now() + timeoutMs;
  while (Date.now() < until) {
    const tab = await chrome.tabs.get(tabId);
    // A newly created tab can still expose its initial empty document.
    const initial = tab.url === "about:blank" && expectedUrl && expectedUrl !== "about:blank";
    if (!tab.pendingUrl && !initial) {
      const { frameTree: { frame } } = await cdp.cdp(tabId, "Page.getFrameTree", {}, Math.max(1, until - Date.now()));
      if (frame.unreachableUrl) throw new Error("The page could not be loaded. Check the tab before continuing.");
      const current = frame.url + (frame.urlFragment || "");
      // No loader is returned for a same-document navigation. Require its exact URL.
      const committed = loaderId === undefined || (loaderId === null
        ? current === new URL(expectedUrl).href : frame.loaderId === loaderId);
      if (committed && current === tab.url && (!previousLoader || previousLoader !== frame.loaderId)) {
        if (historyId != null) {
          const history = await cdp.cdp(tabId, "Page.getNavigationHistory", {}, Math.max(1, until - Date.now()));
          if (history.entries[history.currentIndex]?.id !== historyId) {
            await new Promise(resolve => setTimeout(resolve, 25));
            continue;
          }
        }
        const ready = await cdp.evalJS(tabId,
          "({ href: location.href, ready: document.readyState !== 'loading' })", until - Date.now()
        ).catch(() => null); // A redirect can destroy the execution context.
        if (ready?.ready && ready.href === current && Date.now() < until) return tab;
      }
    }
    await new Promise(resolve => setTimeout(resolve, Math.min(25, Math.max(0, until - Date.now()))));
  }
  throw new DOMException("Navigation timed out. Read the tab before continuing.", "TimeoutError");
}

/**
 * Reactive DOM settle barrier: resolves as soon as the current paint + micro-mutations quiet down
 * (~20-40ms instead of fixed 500ms sleeps), or waits for navigation if a form submission triggered one.
 */
export async function waitReactiveSettle(tabId, prevUrl, maxMs = 300) {
  const tab = await chrome.tabs.get(tabId);
  if (tab.status === "loading" || (prevUrl && tab.url && tab.url !== prevUrl)) {
    await waitForInteractive(tabId, 6000);
    return;
  }
  await cdp
    .evalJS(
      tabId,
      `new Promise((resolve) => {
        let settled = false;
        const done = () => { if (!settled) { settled = true; obs.disconnect(); clearTimeout(hard); clearTimeout(quiet); resolve(true); } };
        let quiet = setTimeout(done, 25);
        const hard = setTimeout(done, ${maxMs});
        const obs = new MutationObserver(() => {
          clearTimeout(quiet);
          quiet = setTimeout(done, 25);
        });
        if (document.documentElement) {
          obs.observe(document.documentElement, { childList: true, subtree: true, attributes: true, characterData: true });
        }
        requestAnimationFrame(() => {});
      })`
    )
    .catch(() => {});
}

/**
 * Resolves a semantic target inside the page using a reactive MutationObserver barrier.
 * Returns either:
 *   { found: true, nonce, x, y, tag, role, name, checked, isFileInput }
 *   { ambiguous: true, candidates: [{ index, role, name, tag, x, y, snippet }] }
 *   { found: false, reason }
 */
async function resolveSemanticInPage(tabId, { kind, target, timeoutMs = 3500 }) {
  const specJSON = JSON.stringify({ kind, target, timeoutMs });
  return await cdp.evalJS(
    tabId,
    `(async () => {
      const spec = ${specJSON};
      const kind = spec.kind || "click";
      const raw = spec.target;
      const timeoutMs = Number(spec.timeoutMs ?? 3500);

      function norm(s) {
        return String(s || "").replace(/\\s+/g, " ").trim().toLowerCase();
      }

      function isVisible(el) {
        if (!el || !el.isConnected) return false;
        const style = getComputedStyle(el);
        if (style.display === "none" || style.visibility === "hidden") return false;
        const tag = (el.tagName || "").toLowerCase();
        const type = (el.type || "").toLowerCase();
        const allowTransparent = tag === "input" && (type === "checkbox" || type === "radio" || type === "file");
        if (!allowTransparent && parseFloat(style.opacity) === 0) return false;
        const rect = el.getBoundingClientRect();
        return rect.width > 0 && rect.height > 0;
      }

      function labelFor(el) {
        const parts = [];
        const aria = el.getAttribute("aria-label");
        if (aria) parts.push(aria);
        const labelledBy = el.getAttribute("aria-labelledby");
        if (labelledBy) {
          for (const id of labelledBy.split(/\\s+/)) {
            const ref = document.getElementById(id);
            if (ref) parts.push(ref.innerText || ref.textContent || "");
          }
        }
        if (el.id) {
          const lbl = document.querySelector('label[for="' + CSS.escape(el.id) + '"]');
          if (lbl) parts.push(lbl.innerText || lbl.textContent || "");
        }
        const wrapLabel = el.closest("label");
        if (wrapLabel) parts.push(wrapLabel.innerText || wrapLabel.textContent || "");
        if (el.placeholder) parts.push(el.placeholder);
        if (el.title) parts.push(el.title);
        if (el.alt) parts.push(el.alt);
        if (el.tagName === "INPUT" && ["button", "submit", "reset"].includes((el.type || "").toLowerCase()) && el.value) {
          parts.push(el.value);
        }
        const txt = (el.innerText || el.textContent || "").replace(/\\s+/g, " ").trim();
        if (txt && txt.length <= 200) parts.push(txt);
        if (el.name) parts.push(el.name);
        return parts.map((p) => String(p || "").replace(/\\s+/g, " ").trim()).filter(Boolean);
      }

      function rowTextFor(el) {
        const row = el.closest("li, tr, [role='listitem'], [role='row'], .todo, .view, article");
        if (!row) return "";
        return (row.innerText || row.textContent || "").replace(/\\s+/g, " ").trim();
      }

      function roleOf(el) {
        const explicit = el.getAttribute("role");
        if (explicit) return explicit.toLowerCase();
        const tag = el.tagName.toLowerCase();
        if (tag === "a" && el.hasAttribute("href")) return "link";
        if (tag === "button") return "button";
        if (tag === "textarea") return "textbox";
        if (tag === "select") return "combobox";
        if (tag === "input") {
          const t = (el.type || "text").toLowerCase();
          if (t === "checkbox") return "checkbox";
          if (t === "radio") return "radio";
          if (t === "submit" || t === "button" || t === "reset") return "button";
          if (t === "file") return "file";
          return "textbox";
        }
        if (el.isContentEditable) return "textbox";
        return tag;
      }

      function scoreText(haystack, needle) {
        const h = norm(haystack);
        const n = norm(needle);
        if (!h || !n) return 0;
        if (h === n) return 100;
        if (h.startsWith(n)) return 88;
        const escaped = n.replace(/[.*+?^\${}()|[\\]\\\\]/g, "\\\\$&");
        if (new RegExp("(^|\\\\b)" + escaped + "(\\\\b|$)").test(h)) return 78;
        if (h.includes(n)) return 64;
        return 0;
      }

      function findMatches() {
        const queryName = typeof raw === "string" ? raw : (raw && typeof raw === "object" ? (raw.name || raw.text || "") : "");
        const wantRole = raw && typeof raw === "object" && raw.role ? norm(raw.role) : null;
        const nearText = raw && typeof raw === "object" && raw.near ? norm(raw.near) : null;

        // Keep all CSS matches. Picking a default here hid ambiguity and applied index twice.
        if (raw && typeof raw === "object" && typeof raw.css === "string") {
          return Array.from(document.querySelectorAll(raw.css))
            .filter(el => kind === "upload" || isVisible(el))
            .filter(el => !wantRole || roleOf(el) === wantRole)
            .filter(el => !nearText || scoreText(rowTextFor(el), nearText) >= 60)
            .filter(el => !queryName || labelFor(el).some(l => scoreText(l, queryName) >= 60))
            .map(el => ({ el, score: 100 }));
        }

        // 2. Specialized upload lookup: direct <input type="file"> first
        if (kind === "upload" && !nearText && !wantRole) {
          const fileInputs = Array.from(document.querySelectorAll('input[type="file"]'));
          if (fileInputs.length === 1 && (!queryName || queryName === "file")) {
            return [{ el: fileInputs[0], score: 100 }];
          }
          if (fileInputs.length) {
            const scored = fileInputs.map((el) => {
              const best = Math.max(
                ...labelFor(el).map((l) => scoreText(l, queryName)),
                scoreText(rowTextFor(el), queryName),
                queryName ? 0 : 80
              );
              return { el, score: best };
            }).filter(item => item.score >= 60).sort((a, b) => b.score - a.score);
            if (scored.length) return scored;
          }
        }

        // 3. Candidate pool by kind
        let selector = 'button, a[href], input, textarea, select, [role="button"], [role="link"], [role="tab"], [role="menuitem"], [role="checkbox"], [role="switch"], [role="radio"], [role="option"], [role="textbox"], [role="searchbox"], [role="combobox"], [contenteditable="true"], summary, label';
        if (kind === "check" || kind === "uncheck") {
          selector = 'input[type="checkbox"], [role="checkbox"], [role="switch"]';
        } else if (kind === "select") {
          selector = "select";
        } else if (kind === "fill") {
          selector = 'input:not([type="hidden"]):not([type="checkbox"]):not([type="radio"]):not([type="submit"]):not([type="button"]):not([type="reset"]):not([type="file"]), textarea, [contenteditable="true"], [role="textbox"], [role="searchbox"], [role="combobox"]';
        }

        const nodes = Array.from(document.querySelectorAll(selector)).filter(isVisible);
        const scored = [];
        for (const el of nodes) {
          const r = roleOf(el);
          if (wantRole && r !== wantRole) continue;
          const labels = labelFor(el);
          let best = 0;
          if (!queryName) {
            best = nodes.length === 1 ? 95 : 50;
          } else {
            for (const l of labels) {
              best = Math.max(best, scoreText(l, queryName));
            }
            if (!nearText && (kind === "check" || kind === "uncheck")) {
              const rowTxt = rowTextFor(el);
              if (rowTxt) best = Math.max(best, Math.min(95, scoreText(rowTxt, queryName)));
            }
          }
          if (nearText) {
            const rowTxt = rowTextFor(el);
            const nearScore = scoreText(rowTxt, nearText);
            if (nearScore < 60 || (queryName && best < 60)) continue;
            best = Math.max(best, 70) + Math.round(nearScore / 10);
          }
          // Prefer real interactive elements over wrapping <label> if tie
          if (el.tagName === "LABEL" && best > 0) best -= 4;
          if (best >= 60) scored.push({ el, score: best });
        }

        // Fallback: if click target didn't match an interactive element, check clickable headings/spans/divs
        if (scored.length === 0 && kind === "click" && queryName && !nearText && !wantRole) {
          const walker = document.createTreeWalker(document.body || document.documentElement, NodeFilter.SHOW_ELEMENT);
          let cur;
          while ((cur = walker.nextNode())) {
            if (!isVisible(cur) || cur.children.length > 3) continue;
            const txt = (cur.innerText || "").replace(/\\s+/g, " ").trim();
            const s = scoreText(txt, queryName);
            if (s >= 80) scored.push({ el: cur, score: s - 5 });
          }
        }

        scored.sort((a, b) => b.score - a.score);
        return scored;
      }

      function packWinner(el) {
        const nonce = "fdtx_" + Math.random().toString(36).slice(2, 10);
        el.setAttribute("data-fd-tx", nonce);
        el.scrollIntoView({ block: "center", inline: "center", behavior: "instant" });
        const rect = el.getBoundingClientRect();
        const isFile = el.tagName === "INPUT" && (el.type || "").toLowerCase() === "file";
        const checked = el.tagName === "INPUT" && (el.type === "checkbox" || el.type === "radio")
          ? Boolean(el.checked)
          : el.getAttribute("aria-checked") === "true";
        return {
          found: true,
          nonce,
          x: rect.left + rect.width / 2,
          y: rect.top + rect.height / 2,
          tag: el.tagName.toLowerCase(),
          role: roleOf(el),
          name: (labelFor(el)[0] || rowTextFor(el) || "").slice(0, 120),
          checked,
          isFileInput: isFile,
        };
      }

      function evaluateOnce() {
        const matches = findMatches();
        if (matches.length === 0) return null;
        if (raw && typeof raw === "object" && typeof raw.index === "number") {
          const picked = matches[raw.index];
          return picked ? packWinner(picked.el) : null;
        }
        const top = matches[0];
        const tied = matches.filter((m) => m.el !== top.el && top.score - m.score <= 4);
        if (tied.length && (top.score < 98 || tied[0].score === top.score)) {
          const list = [top, ...tied].slice(0, 6).map((m, idx) => {
            const rect = m.el.getBoundingClientRect();
            return {
              index: idx,
              role: roleOf(m.el),
              tag: m.el.tagName.toLowerCase(),
              label: (labelFor(m.el)[0] || rowTextFor(m.el) || "").slice(0, 100),
              name: (labelFor(m.el)[0] || "").slice(0, 100),
              snippet: rowTextFor(m.el).slice(0, 140),
              x: Math.round(rect.left + rect.width / 2),
              y: Math.round(rect.top + rect.height / 2),
            };
          });
          return { ambiguous: true, candidates: list };
        }
        return packWinner(top.el);
      }

      const immediate = evaluateOnce();
      if (immediate) return immediate;
      if (timeoutMs <= 0) {
        return { found: false, reason: "No matching element found for " + JSON.stringify(raw) };
      }

      return await new Promise((resolve) => {
        let done = false;
        const finish = (val) => {
          if (done) return;
          done = true;
          obs.disconnect();
          clearInterval(poll);
          clearTimeout(timer);
          resolve(val);
        };
        const check = () => {
          const res = evaluateOnce();
          if (res) finish(res);
        };
        const obs = new MutationObserver(check);
        if (document.documentElement) {
          obs.observe(document.documentElement, { childList: true, subtree: true, attributes: true, characterData: true });
        }
        const poll = setInterval(check, 120);
        const timer = setTimeout(() => {
          finish({ found: false, reason: "Timed out after " + timeoutMs + "ms waiting for " + JSON.stringify(raw) });
        }, timeoutMs);
      });
    })()`,
    timeoutMs + 3000
  );
}

/**
 * Resolves a tagged `[data-fd-tx="<nonce>"]` node to its CDP backendNodeId and cleans up the tag.
 */
async function resolveNonceToBackendNodeId(tabId, nonce) {
  const evalRes = await cdp.cdp(
    tabId,
    "Runtime.evaluate",
    { expression: `document.querySelector('[data-fd-tx="${nonce}"]')`, returnByValue: false },
    4000
  );
  const objectId = evalRes?.result?.objectId;
  if (!objectId) return null;
  const desc = await cdp.cdp(tabId, "DOM.describeNode", { objectId }, 4000).catch(() => null);
  await cdp
    .cdp(
      tabId,
      "Runtime.callFunctionOn",
      { objectId, functionDeclaration: `function() { this.removeAttribute("data-fd-tx"); }`, returnByValue: true },
      2000
    )
    .catch(() => {});
  await cdp.releaseObject(tabId, objectId);
  return desc?.node?.backendNodeId ?? null;
}

/**
 * Reactive waitFor text or CSS selector inside the page, resilient across full page navigations.
 * Runs short in-page MutationObserver slices so a mid-wait navigation (which destroys the old
 * document's execution context) transparently continues waiting in the newly loaded document.
 */
async function waitForInPage(tabId, { text, selector, timeoutMs = 6000 }, signal) {
  signal.throwIfAborted();
  let cancel;
  const interrupted = new Promise((_, reject) => {
    cancel = () => reject(signal.reason);
    signal.addEventListener("abort", cancel, { once: true });
  });
  try {
    // An in-flight read-only observer expires at the end of its current slice.
    // Never start another slice after the person takes the tab.
    return await Promise.race([observePage(tabId, text, selector, timeoutMs, signal), interrupted]);
  } finally {
    signal.removeEventListener("abort", cancel);
  }
}

async function observePage(tabId, text, selector, timeoutMs, signal) {
  const deadline = Date.now() + Math.max(0, timeoutMs);
  while (true) {
    signal.throwIfAborted();
    const remaining = deadline - Date.now();
    if (remaining <= 0) {
      return { ok: false, reason: "Timed out waiting for " + (text || selector) };
    }
    const sliceMs = Math.min(remaining, 2500);
    const spec = JSON.stringify({ text: text || "", selector: selector || "", timeoutMs: sliceMs });
    try {
      const res = await cdp.evalJS(
        tabId,
        `(async () => {
          const spec = ${spec};
          const needle = spec.text.toLowerCase();
          function matched() {
            if (spec.selector && document.querySelector(spec.selector)) return true;
            if (needle && (document.body?.innerText || "").toLowerCase().includes(needle)) return true;
            return false;
          }
          if (matched()) return { ok: true };
          return await new Promise((resolve) => {
            let done = false;
            const finish = (v) => {
              if (done) return;
              done = true;
              obs.disconnect();
              clearInterval(poll);
              clearTimeout(timer);
              resolve(v);
            };
            const check = () => { if (matched()) finish({ ok: true }); };
            const obs = new MutationObserver(check);
            if (document.documentElement) {
              obs.observe(document.documentElement, { childList: true, subtree: true, attributes: true, characterData: true });
            }
            const poll = setInterval(check, 100);
            const timer = setTimeout(() => finish({ ok: false }), spec.timeoutMs);
          });
        })()`,
        sliceMs
      );
      if (res?.ok && Date.now() <= deadline) return { ok: true };
    } catch {
      // Navigation or transient context teardown while page transitions; keep waiting until deadline.
      await new Promise((r) => setTimeout(r, Math.min(120, Math.max(0, deadline - Date.now()))));
    }
  }
}

/**
 * Fast, token-compact structured reader & Affordance IR generator (<5ms in-page).
 */
export async function readInPage(tabId, { what = "affordances", selector } = {}) {
  const spec = JSON.stringify({ what, selector: selector || "" });
  return await cdp.evalJS(
    tabId,
    `(() => {
      const spec = ${spec};
      const clean = (s) => String(s || "").replace(/\\s+/g, " ").trim();
      const vis = (el) => {
        if (!el || !el.isConnected) return false;
        const st = getComputedStyle(el);
        if (st.display === "none" || st.visibility === "hidden") return false;
        const r = el.getBoundingClientRect();
        return r.width > 0 && r.height > 0;
      };
      if (spec.selector) {
        const nodes = Array.from(document.querySelectorAll(spec.selector)).filter(vis);
        return nodes.map((n) => clean(n.innerText || n.textContent)).filter(Boolean);
      }
      if (spec.what === "title") return document.title || "";
      if (spec.what === "text") return clean(document.body?.innerText || "").slice(0, 8000);
      if (spec.what === "headings") {
        return Array.from(document.querySelectorAll("h1,h2,h3,h4,[role='heading']"))
          .filter(vis)
          .map((h) => ({ level: h.tagName.toLowerCase(), text: clean(h.innerText) }))
          .filter((h) => h.text);
      }
      if (spec.what === "list") {
        return Array.from(document.querySelectorAll("li, [role='listitem']"))
          .filter(vis)
          .map((li) => {
            const cb = li.querySelector('input[type="checkbox"], [role="checkbox"]');
            const entry = { text: clean(li.innerText) };
            if (cb) entry.checked = cb.tagName === "INPUT" ? Boolean(cb.checked) : cb.getAttribute("aria-checked") === "true";
            return entry;
          })
          .filter((x) => x.text);
      }
      if (spec.what === "links") {
        return Array.from(document.querySelectorAll("a[href]"))
          .filter(vis)
          .slice(0, 80)
          .map((a) => ({ text: clean(a.innerText), href: a.href }))
          .filter((a) => a.text);
      }
      // Default: compact Affordance IR with normalized 100x100 viewport geometry
      const vw = Math.max(1, window.innerWidth);
      const vh = Math.max(1, window.innerHeight);
      const items = [];
      const nodes = Array.from(
        document.querySelectorAll('h1,h2,h3,button,a[href],input,textarea,select,[role="button"],[role="link"],[role="tab"],[role="checkbox"],[role="textbox"],[contenteditable="true"]')
      ).filter(vis).slice(0, 120);
      for (const el of nodes) {
        const r = el.getBoundingClientRect();
        const role = el.getAttribute("role") || el.tagName.toLowerCase();
        const name = clean(el.getAttribute("aria-label") || el.placeholder || el.innerText || el.value || el.name || "").slice(0, 100);
        if (!name && role !== "input" && role !== "textarea") continue;
        const box = [
          Math.round((r.left / vw) * 100),
          Math.round((r.top / vh) * 100),
          Math.round((r.width / vw) * 100),
          Math.round((r.height / vh) * 100),
        ];
        const entry = { role, name, box };
        if (el.tagName === "INPUT" && (el.type === "checkbox" || el.type === "radio")) entry.checked = Boolean(el.checked);
        else if ("value" in el && el.value && el.value !== name && el.type !== "password") entry.value = String(el.value).slice(0, 80);
        items.push(entry);
      }
      return { title: document.title || "", url: location.href, affordances: items };
    })()`
  );
}

/**
 * Shadow API primitive: executes an authenticated fetch() directly inside the tab's origin.
 */
export async function fetchInPage(tabId, { url, method = "GET", headers = {}, body = null }) {
  const spec = JSON.stringify({ url, method, headers, body });
  return await cdp.evalJS(
    tabId,
    `(async () => {
      const spec = ${spec};
      const opts = { method: spec.method || "GET", credentials: "include" };
      if (spec.headers && Object.keys(spec.headers).length > 0) opts.headers = spec.headers;
      if (spec.body !== null && spec.body !== undefined) {
        opts.body = typeof spec.body === "string" ? spec.body : JSON.stringify(spec.body);
      }
      const resp = await fetch(spec.url, opts);
      const ct = resp.headers.get("content-type") || "";
      const rawText = await resp.text();
      let parsed = rawText.slice(0, 12000);
      if (ct.includes("application/json")) {
        try { parsed = JSON.parse(rawText); } catch {}
      }
      return { status: resp.status, ok: resp.ok, contentType: ct, body: parsed };
    })()`
  );
}

/**
 * Read the live control for both numeric and semantic targets. Never toggle blindly.
 */
async function checked(tabId, backendNodeId) {
  return cdp.withNode(tabId, backendNodeId, async objectId => {
    const { result } = await cdp.cdp(tabId, "Runtime.callFunctionOn", {
      objectId,
      functionDeclaration: `function() {
        if (typeof this.checked === "boolean") return this.checked;
        const value = this.getAttribute("aria-checked");
        return value === "true" ? true : value === "false" ? false : null;
      }`,
      returnByValue: true,
    });
    if (typeof result?.value !== "boolean") throw new Error("Cannot verify this checkbox. Read the tab.");
    return result.value;
  });
}

async function setChecked(tabId, backendNodeId, desired, nameTag, prevUrl, connection) {
  if (await checked(tabId, backendNodeId) === desired) return;
  cdp.checkControl(tabId, connection);
  await cdp.click(tabId, { backendNodeId, nameTag });
  await waitReactiveSettle(tabId, prevUrl);
  if (await checked(tabId, backendNodeId) !== desired) throw new Error("Checkbox did not change. Read the tab.");
}

export async function runTransaction(
  tabId,
  steps,
  { nameTag = "Front Desk", closeAfter = false, deadlineAt = null } = {}
) {
  const startedAt = Date.now();
  const clampTimeout = (requested) => {
    if (deadlineAt == null) return requested;
    return Math.max(0, Math.min(requested, deadlineAt - Date.now()));
  };
  const { control: connection } = await cdp.ensureAttached(tabId);
  const outputs = [];
  let closed = false;

  for (let i = 0; i < steps.length; i++) {
    await cdp.ensureOverlay(tabId);
    cdp.checkControl(tabId, connection);
    const step = steps[i] || {};
    const op = String(step.op || step.action || "").toLowerCase();
    if (deadlineAt != null && Date.now() >= deadlineAt) {
      return {
        ok: false,
        timedOut: true,
        failedStep: i,
        op,
        reason: "Transaction reached its time limit before completing all steps.",
        outputs,
        durationMs: Date.now() - startedAt,
        tabId,
        closed: false,
      };
    }
    const tabBefore = await chrome.tabs.get(tabId).catch(() => null);
    const prevUrl = tabBefore?.url || "";
    cdp.checkControl(tabId, connection);

    if (op === "goto" || op === "navigate") {
      await navigate(tabId, step.url, clampTimeout(step.timeoutMs || 10_000));
      continue;
    }

    if (op === "waitfor" || op === "wait") {
      const requested = step.timeoutMs || 6000;
      const effective = clampTimeout(requested);
      const waitRes = await waitForInPage(tabId, {
        text: step.text || (typeof step.target === "string" ? step.target : ""),
        selector: step.selector || step.css || "",
        timeoutMs: effective,
      }, connection.signal);
      cdp.checkControl(tabId, connection);
      if (!waitRes?.ok) {
        const hitBudget = deadlineAt != null && effective < requested;
        return {
          ok: false,
          timedOut: hitBudget,
          failedStep: i,
          op,
          reason: hitBudget
            ? "Transaction reached its time limit while waiting for the page."
            : (waitRes?.reason || "waitFor timed out"),
          outputs,
          durationMs: Date.now() - startedAt,
          tabId,
          closed: false,
        };
      }
      continue;
    }

    if (op === "read") {
      const data = await readInPage(tabId, { what: step.what || "affordances", selector: step.selector || step.css });
      outputs.push({ step: i, op: "read", key: step.as || null, value: data });
      continue;
    }

    if (op === "eval") {
      const val = await cdp.evalJS(tabId, step.expression || step.code || "");
      outputs.push({ step: i, op: "eval", key: step.as || null, value: val });
      continue;
    }

    if (op === "fetch") {
      const res = await fetchInPage(tabId, {
        url: step.url,
        method: step.method || "GET",
        headers: step.headers || {},
        body: step.body ?? null,
      });
      outputs.push({ step: i, op: "fetch", key: step.as || null, value: res });
      continue;
    }

    if (op === "key") {
      const rawChords = Array.isArray(step.chords)
        ? step.chords
        : String(step.keys || step.key || "")
            .split(/\s+/)
            .filter(Boolean)
            .map((k) => {
              const parts = k.split("+");
              return { modifiers: parts.slice(0, -1), key: parts[parts.length - 1] };
            });
      await cdp.pressKeys(tabId, rawChords);
      await waitReactiveSettle(tabId, prevUrl);
      continue;
    }

    if (op === "type" || op === "paste") {
      await cdp.insertText(tabId, String(step.text ?? step.value ?? ""));
      await waitReactiveSettle(tabId, prevUrl);
      continue;
    }

    if (op === "close") {
      await cdp.closeTab(tabId, connection);
      closed = true;
      break;
    }

    if (op === "drag") {
      if (step.path !== undefined) {
        if (step.from !== undefined || step.to !== undefined) throw new Error("Use path alone for a custom drag.");
        await cdp.drag(tabId, { path: step.path, modifiers: step.modifiers, holdMs: step.holdMs, nameTag, deadlineAt });
      } else {
        if (step.modifiers !== undefined || step.holdMs !== undefined) throw new Error("Use a drag path for modifiers or a hold.");
        const point = p => Array.isArray(p) && p.length === 2 && p.every(Number.isFinite);
        if (!point(step.from) || !point(step.to)) throw new Error("Drag requires from and to points [x,y].");
        await cdp.drag(tabId, {
          fromX: step.from[0], fromY: step.from[1], toX: step.to[0], toY: step.to[1], nameTag, deadlineAt,
        });
      }
      await waitReactiveSettle(tabId, prevUrl);
      continue;
    }

    if (op === "select" || op === "hover" || op === "scroll" || op === "click" || op === "fill" || op === "set" || op === "check" || op === "uncheck" || op === "upload" || op === "download") {
      const kind = op === "set" ? "fill" : op === "download" ? "click" : op;
      const target = step.target;

      const point = Array.isArray(target) && target.length === 2 && target.every(Number.isFinite);
      if (point && !["hover", "scroll", "click", "upload"].includes(kind)) throw new Error("Use an element or label for this action.");
      let backendNodeId = step.backendNodeId;
      if (!point && backendNodeId == null) {
        if (step.elementId != null) throw new Error("This element is no longer available. Read the tab.");
        const resolved = await resolveSemanticInPage(tabId, {
          kind,
          target,
          timeoutMs: clampTimeout(step.timeoutMs ?? 3500),
        });

        if (resolved?.ambiguous) {
          return {
            ok: false,
            ambiguous: true,
            reason: "Several controls match. Specify a row, role or index before continuing.",
            failedStep: i,
            op,
            target,
            candidates: resolved.candidates,
            outputs,
            durationMs: Date.now() - startedAt,
            tabId,
            closed: false,
          };
        }

        if (!resolved?.found) {
          return {
            ok: false,
            notFound: true,
            failedStep: i,
            op,
            target,
            reason: resolved?.reason || `Could not find target for ${op}`,
            outputs,
            durationMs: Date.now() - startedAt,
            tabId,
            closed: false,
          };
        }

        backendNodeId = await resolveNonceToBackendNodeId(tabId, resolved.nonce);
        if (backendNodeId == null) throw new Error("The control moved. Read the tab before continuing.");
      }
      cdp.checkControl(tabId, connection);
      if (deadlineAt != null && Date.now() >= deadlineAt) {
        throw new DOMException("The command expired while locating the control. Read the tab.", "TimeoutError");
      }
      const location = point ? { x: target[0], y: target[1] } : { backendNodeId };
      if (op === "check" || op === "uncheck") {
        await setChecked(tabId, backendNodeId, op === "check", nameTag, prevUrl, connection);
        continue;
      }
      if (op === "select") {
        await cdp.selectOption(tabId, backendNodeId, step.value, connection);
      } else if (op === "hover") {
        await cdp.hover(tabId, { ...location, nameTag });
      } else if (op === "scroll") {
        const { direction = "down", pages = 1 } = step;
        if (!["up", "down", "left", "right"].includes(direction) || !Number.isSafeInteger(pages) || pages < 1) {
          throw new Error("Scroll needs a direction and a positive whole number of pages.");
        }
        await cdp.scroll(tabId, { ...location, direction, pages, nameTag });
      } else if (op === "download") {
        const guid = await cdp.download(tabId, async () => {
          await cdp.click(tabId, { ...location, nameTag });
          await waitReactiveSettle(tabId, prevUrl);
        }, deadlineAt);
        outputs.push({ step: i, op, key: step.as || null, value: guid });
        continue;
      } else if (op === "click") {
        await cdp.click(tabId, {
          ...location, button: step.button || "left", count: step.count || 1, modifiers: step.modifiers || [], nameTag,
        });
      } else if (kind === "fill") {
        await cdp.setValue(tabId, { backendNodeId, text: String(step.value ?? step.text ?? ""), nameTag });
        if (step.enter) {
          cdp.checkControl(tabId, connection);
          await cdp.pressKeys(tabId, [{ key: "Return", modifiers: [] }]);
        }
      } else {
        const files = Array.isArray(step.files) ? step.files : step.file ? [step.file] : [];
        const result = await cdp.uploadFiles(tabId, {
          ...location, files, nameTag, receipt: step.receipt, timeoutMs: step.timeoutMs, deadlineAt,
        }, () => waitReactiveSettle(tabId, prevUrl));
        if (step.receipt) outputs.push({ step: i, op, key: step.as || null, value: result.receipt });
        continue;
      }
      await waitReactiveSettle(tabId, prevUrl);
      continue;
    }

    return {
      ok: false,
      failedStep: i,
      op,
      reason: `Unknown transaction op "${op}".`,
      outputs,
      durationMs: Date.now() - startedAt,
      tabId,
      closed: false,
    };
  }

  let finalTitle = "";
  let finalUrl = "";
  let finalState = null;
  if (!closed) {
    cdp.checkControl(tabId, connection);
    const tabMeta = await chrome.tabs.get(tabId);
    finalTitle = tabMeta.title || "";
    finalUrl = tabMeta.url || "";
    if (!closeAfter && outputs.length === 0) {
      finalState = await cdp.readState(tabId, tabMeta, { compact: true });
    }
  }

  if (closeAfter && !closed) {
    await cdp.closeTab(tabId, connection);
    closed = true;
  }

  return {
    ok: true,
    tabId,
    title: finalTitle,
    url: finalUrl,
    stepCount: steps.length,
    outputs,
    closed,
    durationMs: Date.now() - startedAt,
    state: finalState,
  };
}
