// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

const field = document.querySelector("input");
const save = document.querySelector("button");
const status = document.querySelector("output");

chrome.storage.local.get(["profileLabel", "frontDeskExtensionInstanceId"]).then((settings) => {
  field.value = settings.profileLabel || "";
  if (settings.frontDeskExtensionInstanceId) {
    field.placeholder = "Profile " + settings.frontDeskExtensionInstanceId.slice(0, 8);
  }
  field.disabled = save.disabled = false;
}).catch(() => { status.textContent = "Reopen to try again."; });

field.addEventListener("input", () => { status.textContent = ""; });
document.querySelector("form").addEventListener("submit", async (event) => {
  event.preventDefault();
  field.disabled = save.disabled = true;
  try {
    field.value = field.value.trim();
    await chrome.storage.local.set({ profileLabel: field.value });
    status.textContent = "Saved";
  } catch {
    status.textContent = "Couldn’t save. Try again.";
  } finally {
    field.disabled = save.disabled = false;
  }
});
