TextEdit
- When TextEdit opens on its Open panel, click Cancel or run `key super+n` for a new document. A new document's window is titled "Untitled", "Untitled 2" and so on.
- The document is the text entry area. `set <id> <text>` replaces all of its text; `paste` inserts long or multi-line text at the insertion point; `type` adds a few words there.
- To put the insertion point at the end, `select <id> <its last words> --after`.
- `menu Format > Make Plain Text` (or `Make Rich Text`) and `key super+shift+t` can be disabled by macOS while TextEdit is in the background; if they return `[menu_not_found]` or `[waiting_for_person]`, do not retry `menu Format` (opening the top-level menu steals focus). Keep writing with `set` and choose the format or save via the Save sheet instead.
- Saving: `key super+s` opens the Save sheet when available. If it returns `[needs_front]` or `[menu_not_found]` and you intend to close a document you created, click that document's Close button to open the Save sheet in the background. Set Save As to the filename alone. TextEdit can turn a path there into a single filename in the current folder.
- Expand the sheet to select a visible writable sidebar location (Desktop, Documents, Downloads) by ID. If Save is disabled in the expanded sheet, collapse it and check Where again. Click Save by ID only after verifying the folder and filename. If the destination is unavailable in the background, ask the user to select it.
- Closing an unsaved document asks whether to keep it (Delete, Cancel, Save). Ask the user before choosing Delete.
