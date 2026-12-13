// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

// Keep the source private and only as long as the bounded tab log. Chrome's
// download history uses integer IDs, not the GUID supplied by the debugger.
const downloadSources = new WeakMap();

async function downloadFile(entry) {
  const source = downloadSources.get(entry);
  if (!source || entry.state !== "completed") return;
  if (source.file) return source.file;
  const { url } = source;
  // A name, size or "latest download" is never sufficient to choose a file.
  // A repeated URL is ambiguous even if only one result still exists.
  const matches = await chrome.downloads.search({ url, limit: 2 });
  if (matches.length !== 1) return;
  const [item] = matches;
  const started = Date.parse(item.startTime);
  const ended = Date.parse(item.endTime);
  if (item.url !== url || item.finalUrl !== url || item.state !== "complete" || !item.exists ||
      item.danger !== "safe" || item.incognito || item.fileSize !== entry.receivedBytes ||
      !Number.isFinite(started) || !Number.isFinite(ended) || started > ended ||
      ended < entry.at || started > entry.completedAt) return;
  // Later reads need only the original revision. The host rechecks the
  // actual file on every read and again before allowing an attachment.
  const file = { guid: entry.guid, path: item.filename, ended };
  downloadSources.set(entry, { file });
  return file;
}

// One instance per debugger attachment. A download belongs to the click only
// if it began after capture started and was the sole transfer during the wait.
export class Downloads {
  #active = new Map();
  #capture;
  #waiters = new Set();

  begin({ guid, suggestedFilename, url }) {
    const record = { method: "DOWNLOAD", guid, at: Date.now(), state: "inProgress", suggestedFilename, receivedBytes: 0 };
    if (/^(https?:|blob:)/.test(url) && url.length <= 8192) downloadSources.set(record, { url });
    if (this.#active.size >= 50) this.#active.delete(this.#active.keys().next().value);
    this.#active.set(guid, record);
    if (this.#capture) {
      if (this.#capture.record) this.#capture.ambiguous = true;
      else this.#capture.record = record;
      this.#notify();
    }
    return record;
  }

  progress({ guid, state, receivedBytes }) {
    const record = this.#active.get(guid);
    if (!record) return;
    record.state = state;
    record.receivedBytes = receivedBytes;
    if (state === "inProgress") return;
    this.#active.delete(guid);
    record.completedAt = Date.now();
    this.#notify();
  }

  #notify() {
    for (const wake of this.#waiters) wake();
  }

  cancel() {
    if (this.#capture) this.#capture.cancelled = true;
    for (const wake of this.#waiters) wake(true);
  }

  #wait(ready, ms) {
    if (ready() || ms <= 0) return;
    return new Promise(resolve => {
      const wake = force => {
        if (!force && !ready()) return;
        clearTimeout(timer);
        this.#waiters.delete(wake);
        resolve();
      };
      const timer = setTimeout(wake, ms, true);
      this.#waiters.add(wake);
    });
  }

  async capture(click, deadlineAt) {
    if (this.#capture) throw new Error("An export is already in progress in this tab.");
    const watch = {};
    this.#capture = watch;
    try {
      await click();
      const ms = Math.min(5000, (deadlineAt ?? Infinity) - Date.now());
      await this.#wait(() => watch.cancelled || watch.ambiguous ||
        (watch.record && watch.record.state !== "inProgress"), ms);
      if (watch.cancelled) throw new DOMException("Tab control changed. Do not repeat the export.", "AbortError");
      if (watch.ambiguous || watch.record?.state !== "completed") {
        throw new DOMException("Could not confirm one download. Inspect the tab’s network log. Do not repeat the export.",
          "DownloadUnconfirmedError");
      }
      return watch.record.guid;
    } finally {
      this.#capture = null;
    }
  }

  async snapshot(log, guid) {
    // An export click already identifies the transfer. Avoid sending the
    // other 39 records through the bridge or rechecking their files.
    if (guid) log = log.filter(item => item.guid === guid);
    // A click can settle just before the file completes. Older transfers
    // remain inspectable without delaying every network read.
    const latest = log.findLast(item => item.method === "DOWNLOAD");
    if (latest && Date.now() - latest.at < 500) {
      await this.#wait(() => latest.state !== "inProgress", 250);
    }
    const requests = log.slice(-40);
    const files = await Promise.all(requests.filter(item => item.method === "DOWNLOAD")
      .map(item => downloadFile(item).catch(() => undefined)));
    return { requests, files: files.filter(Boolean) };
  }
}
