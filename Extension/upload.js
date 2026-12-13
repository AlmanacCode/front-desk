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

// Chrome can discard response bodies for file requests. Keep only size,
// status and request IDs during one assignment. The response and the site's
// message can arrive in either order.
export class UploadWrites {
  #writes = new Map();
  #notify;
  #blocked = false;

  observe(method, event) {
    const { requestId } = event;
    let entry = this.#writes.get(requestId);
    // ExtraInfo can precede requestWillBeSent. Retain no headers or bodies.
    if (method === "Network.requestWillBeSentExtraInfo") {
      const headers = event.headers;
      const bytes = Number(headers["Content-Length"] ?? headers["content-length"]);
      if (!Number.isSafeInteger(bytes) || bytes < 0) return;
      entry ??= {};
      entry.bytes = bytes;
      entry.multipart = /^multipart\/form-data;/i.test(headers["Content-Type"] ?? headers["content-type"]);
    } else if (method === "Network.requestWillBeSent") {
      const { request, type, redirectResponse } = event;
      if (redirectResponse || !["XHR", "Fetch"].includes(type) ||
          !["POST", "PUT", "PATCH"].includes(request.method) || !request.hasPostData) {
        this.#writes.delete(requestId);
        return;
      }
      entry ??= {};
      entry.started = true;
    } else if (!entry?.started) {
      return;
    } else if (method === "Network.responseReceived") {
      const { status, fromServiceWorker, fromDiskCache } = event.response;
      entry.ok = status >= 200 && status < 300 && status !== 202 && !fromServiceWorker && !fromDiskCache;
    } else if (method === "Network.loadingFinished") {
      entry.done = true;
    } else if (method === "Network.loadingFailed") {
      entry.ok = false;
    } else {
      return;
    }
    if (!this.#writes.has(requestId) && this.#writes.size >= 8) this.#blocked = true;
    if (!this.#blocked) this.#writes.set(requestId, entry);
    this.#notify?.();
  }

  cancel() {
    this.#blocked = true;
    this.#notify?.();
  }

  result(bytes) {
    if (this.#blocked) return false;
    const matches = [...this.#writes.values()].filter(write => write.started &&
      (write.multipart ? write.bytes > bytes : write.bytes === bytes));
    if (matches.length > 1 || matches[0]?.ok === false) return false;
    if (matches[0]?.done && matches[0].ok) return true;
    return null;
  }

  async confirmed(bytes, until) {
    const current = this.result(bytes);
    if (current !== null || Date.now() >= until) return current === true;
    let timer;
    try {
      return await new Promise(resolve => {
        timer = setTimeout(() => resolve(false), until - Date.now());
        this.#notify = () => {
          const value = this.result(bytes);
          if (value !== null) resolve(value);
        };
      });
    } finally {
      clearTimeout(timer);
      this.#notify = null;
    }
  }
}
