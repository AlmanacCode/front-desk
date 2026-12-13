// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

// Serialized into the input's own document. The remote object is held only for
// this assignment. Never send local file paths to the page.
export function observeUpload(receipt) {
  const input = this;
  const doc = input.ownerDocument;
  const automatic = typeof receipt === "string";
  const prefix = automatic ? receipt : receipt?.prefix;
  const scope = automatic ? input.form || doc : doc;
  const selector = automatic ? 'output,[role="status"],[role="alert"],[aria-live="polite"],[aria-live="assertive"]' : receipt?.css;
  const matches = () => Array.from(scope.querySelectorAll(selector));
  if (!input.isConnected || input.disabled || input.type !== "file") return;
  if (receipt && !automatic && matches().length > 1) return;

  const text = node => (node.innerText || "").trim();
  const baseline = () => new Set(matches().map(text));
  let before = receipt ? baseline() : null;
  let captured;
  let cancel;
  let expiry;
  const capture = event => {
    if (event.target !== input || !event.isTrusted) return;
    captured = Array.from(input.files);
    if (receipt) before = baseline();
    dispose();
  };
  const dispose = () => {
    clearTimeout(expiry);
    doc.removeEventListener("input", capture, true);
    cancel?.();
  };
  if (receipt) {
    doc.addEventListener("input", capture, true);
    // A debugger disconnect can prevent the explicit cleanup call.
    expiry = setTimeout(dispose, 10000);
  }

  return {
    dispose,
    root: doc.documentElement,
    files(count) {
      const list = receipt ? captured : input.isConnected && input.files;
      if (list?.length !== count) return;
      const snapshot = Array.from(list);
      if (receipt) snapshot.bytes = snapshot.reduce((total, file) => total + file.size, 0);
      return snapshot;
    },
    async confirm(selected, timeout) {
      const same = () => input.isConnected && input.files?.length === selected.length &&
        selected.every((file, i) => input.files[i] === file);
      if (!receipt) return same();
      const read = () => {
        if (!input.isConnected || input.ownerDocument !== doc || (!same() && input.files?.length !== 0)) return false;
        const nodes = matches();
        if (!automatic && nodes.length > 1) return false;
        const fresh = [];
        for (const node of nodes) {
          if (!node.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true }) ||
              !node.getClientRects().length) continue;
          const value = text(node);
          if (before.has(value) || !value.startsWith(prefix)) continue;
          if (value.length > 512 || /[\p{L}\p{N}]$/u.test(prefix) &&
              /^[\p{L}\p{N}]/u.test(value.slice(prefix.length))) return false;
          fresh.push(value);
        }
        if (!fresh.length) return null;
        if (fresh.length > 1) return false;
        const [value] = fresh;
        return value;
      };
      const immediate = read();
      if (immediate !== null || timeout <= 0) return immediate;
      return new Promise(resolve => {
        const finish = result => {
          cancel = null;
          observer.disconnect();
          clearTimeout(timer);
          resolve(result);
        };
        const observer = new MutationObserver(() => {
          const result = read();
          if (result !== null) finish(result);
        });
        const timer = setTimeout(() => finish(read()), timeout);
        cancel = () => finish(false);
        observer.observe(doc, { childList: true, subtree: true, characterData: true, attributes: true });
      });
    },
  };
}

export function header(headers, field) {
  if (!headers) return;
  const key = Object.keys(headers).find(name => name.toLowerCase() === field);
  if (key) return headers[key];
}

// A transfer is one file on one endpoint in one document. Keep only offsets
// for completed parts. Arrival order is irrelevant and gaps never imply success.
class UploadedRanges {
  #sizes = new Map();
  #covered = 0;
  #source;
  #total;

  add(write) {
    const { range, bytes, source } = write;
    if (this.#sizes.size >= 16384 || !source || (this.#source && source !== this.#source)) return false;
    const match = /^bytes (\d+)-(\d+)\/(\d+)$/i.exec(range);
    if (!match) return false;
    const [start, end, total] = match.slice(1).map(Number);
    if (!Number.isSafeInteger(total) || start > end || end >= total || end - start + 1 !== bytes ||
        this.#sizes.has(start) || (this.#total !== undefined && this.#total !== total)) return false;
    // A resumable endpoint may acknowledge only the contiguous prefix. The
    // last byte still requires a completed success response.
    if (write.ack != null && (start !== this.#covered || write.ack !== `bytes=0-${end}` || end + 1 === total)) return false;
    this.#source = source;
    this.#total = total;
    this.#sizes.set(start, bytes);
    this.#covered += bytes;
    return this.#covered <= total;
  }

  result(bytes) {
    if (this.#total !== bytes) return false;
    if (this.#covered < bytes) return null;
    // Equal byte sums alone can conceal an overlap and an equally large gap.
    let offset = 0;
    while (this.#sizes.has(offset)) offset += this.#sizes.get(offset);
    return offset === bytes;
  }
}

// The response and site's message can arrive in either order. Keep the
// endpoint for comparison only during this assignment. Never read file bodies.
export class UploadWrites {
  #writes = new Map();
  #ranges;
  #lastPart = 0;
  #single;
  #frameId;
  #notify;
  #blocked = false;

  constructor(single, frameId) {
    this.#frameId = frameId;
    this.#single = single;
  }

  // Only a completed, validated range buys more time. Neither unrelated
  // traffic nor a slow connection can extend an explicit deadline.
  deadline(until, limit) {
    return Math.min(limit, Math.max(until, this.#lastPart + 4000));
  }

  observe(method, event) {
    const { requestId } = event;
    let entry = this.#writes.get(requestId);
    // ExtraInfo can precede requestWillBeSent. Keep no payloads or tokens from headers.
    if (method === "Network.requestWillBeSentExtraInfo") {
      const headers = event.headers;
      const bytes = Number(headers["Content-Length"] ?? headers["content-length"]);
      if (!Number.isSafeInteger(bytes) || bytes < 0) return;
      entry ??= {};
      entry.bytes = bytes;
      entry.range = header(headers, "content-range") ?? entry.range;
      entry.multipart = /^multipart\/form-data;/i.test(headers["Content-Type"] ?? headers["content-type"]);
    } else if (method === "Network.requestWillBeSent") {
      const { request, type, redirectResponse } = event;
      if (redirectResponse && entry?.started && entry.range != null) this.cancel();
      if (event.frameId !== this.#frameId || redirectResponse || !["XHR", "Fetch"].includes(type) ||
          !["POST", "PUT", "PATCH"].includes(request.method) || !request.hasPostData) {
        this.#writes.delete(requestId);
        return;
      }
      entry ??= {};
      entry.started = true;
      entry.range ??= header(request.headers, "content-range");
      entry.source = JSON.stringify([event.frameId, event.loaderId, request.method, request.url]);
    } else if (!entry?.started) {
      return;
    } else if (method === "Network.responseReceived") {
      const { status, headers, fromServiceWorker, fromDiskCache } = event.response;
      if (status === 308 && entry.range != null && header(headers, "location") == null) {
        entry.ack = header(headers, "range");
      }
      const completed = status >= 200 && status < 300 && status !== 202;
      entry.ok = (completed || entry.ack != null) && !fromServiceWorker && !fromDiskCache;
    } else if (method === "Network.loadingFinished") {
      entry.done = true;
    } else if (method === "Network.loadingFailed") {
      entry.ok = false;
    } else {
      return;
    }
    if (entry.range != null && entry.started && entry.bytes != null && (entry.done || entry.ok === false)) {
      this.#ranges ??= new UploadedRanges();
      if (!this.#single || !entry.ok || !this.#ranges.add(entry)) this.#blocked = true;
      else this.#lastPart = Date.now();
      this.#writes.delete(requestId);
    } else {
      const limit = entry.range != null ? 64 : 8;
      if (!this.#writes.has(requestId) && this.#writes.size >= limit) this.#blocked = true;
      if (!this.#blocked) this.#writes.set(requestId, entry);
    }
    this.#notify?.();
  }

  cancel() {
    this.#blocked = true;
    this.#notify?.();
  }

  result(bytes) {
    if (this.#blocked) return false;
    const pending = [...this.#writes.values()];
    const matches = pending.filter(write => write.started && write.range == null &&
      (write.multipart ? write.bytes > bytes : write.bytes === bytes));
    if (matches.length > 1 || matches[0]?.ok === false) return false;
    if (pending.some(write => write.started && write.range != null)) return null;
    if (this.#ranges) return matches.length ? false : this.#ranges.result(bytes);
    if (matches[0]?.done && matches[0].ok) return true;
    return null;
  }

  async confirmed(bytes, until, limit = until) {
    const current = this.result(bytes);
    if (Date.now() >= this.deadline(until, limit)) return false;
    if (current !== null) return current;
    let timer;
    try {
      return await new Promise(resolve => {
        const expire = () => {
          const remaining = this.deadline(until, limit) - Date.now();
          if (remaining <= 0) resolve(false);
          else timer = setTimeout(expire, remaining);
        };
        expire();
        this.#notify = () => {
          const value = this.result(bytes);
          if (value !== null) resolve(value && Date.now() < this.deadline(until, limit));
        };
      });
    } finally {
      clearTimeout(timer);
      this.#notify = null;
    }
  }
}
