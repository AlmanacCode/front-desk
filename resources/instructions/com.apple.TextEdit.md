TextEdit
- When TextEdit opens on its Open panel, click Cancel or run `key super+n` for a new document. A new document's window is titled "Untitled", "Untitled 2" and so on.
- The document is the text entry area. `set <id> <text>` replaces all of its text; `paste` inserts long or multi-line text at the insertion point; `type` adds a few words there.
- To put the insertion point at the end, `select <id> <its last words> --after`.
- `menu Format > Make Plain Text` (or `Make Rich Text`) switches the format; `key super+b` and `key super+i` style the selection in rich text.
- Saving: `key super+s` opens the Save sheet when available. If it returns `[needs_front]` and you intend to close a document you created, click that document's Close button to open the sheet. Set Save As to the filename alone. TextEdit can turn a path there into a single filename in the current folder.
- Expand the sheet to select a visible sidebar location by ID. If Save is disabled in the expanded sheet, collapse it and check Where again. Click Save by ID only after verifying the folder and filename. If the destination is unavailable in the background, ask the user to select it.
- Closing an unsaved document asks whether to keep it (Delete, Cancel, Save). Ask the user before choosing Delete.
