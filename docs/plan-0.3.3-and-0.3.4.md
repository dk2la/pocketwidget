# Plan: 0.3.3 fixes and 0.3.4 note selection

Decisions from the 2026-11-28 planning session, after release 0.3.2. 0.3.3 is
an out-of-band fix release and ships before Chats and Mail. Tick an item when
it is done and merged.

## 0.3.3: fixes

Branches `debug/update-banner` and `debug/notes-delete` from develop, then a
PR to master.

### Update windows appear under the widget

Cause: Sparkle 2's standard UI uses normal-level windows, while the widget
panel sits at `.screenSaver` (`Sources/Core/PanelHold.swift`). The "up to
date" and error messages are `NSAlert` with `runModal`, which blocks clicks on
every other window of the app, so the widget stops responding until an
outside click shrinks the panel and uncovers the alert. `AppUpdater` never
begins a `PanelHold` yield, unlike other places that raise a window. This
regressed in 0.3.1, when Settings moved into the widget panel.

- [ ] While any Sparkle window is up, the widget yields below it (a
  `userDriverDelegate` that begins a yield on check and ends it when the
  update session finishes).
- [ ] Every update window can be closed with its button and with Esc.
- [ ] After closing it, the widget responds to clicks right away.

### The Delete button in an open note does not delete

- [ ] Find the real cause before fixing. Candidates: trash failure shown
  nowhere in the list, the title rename on focus loss changing the note's id
  (`NoteFile.id` is the path) before `delete` runs.
- [ ] Every note in the list has a visible delete ✕, including the newest
  (hero) card. Today it only appears on hover, only on "Earlier" rows.
- [ ] A failed delete shows an error to the user. Today it is silent.

### Pocket trash

- [ ] Deleted notes move to a hidden `.pocketNotesTrash` folder inside the notes folder,
  not to the macOS Trash. The note scan skips `.pocketNotesTrash`.
- [ ] A "Trash (N)" row at the bottom of the notes list opens the trashed
  notes. Each has "Restore" and "Delete forever" (forever = macOS Trash).
- [ ] An "Empty trash" button sends everything in `.pocketNotesTrash` to the macOS
  Trash.
- [ ] Notes older than 30 days in `.pocketNotesTrash` move to the macOS Trash on their
  own.
- [ ] After a delete, a short toast shows "Moved to trash · Undo" for a few
  seconds.

## 0.3.4: note selection

Branch `feat/notes-select` from develop, after 0.3.3 ships.

- [ ] A "Select" button in the notes header shows checkboxes on every note.
  Cmd-click and Shift-click also select.
- [ ] Selected notes can be deleted together. They go to `.pocketNotesTrash`, with the
  same undo toast.
- [ ] "Group" creates a subfolder and moves the selected notes into it. A
  group is a folder, so notes stay plain files in Finder.
- [ ] The list shows subfolders as collapsible groups. Today the scan is
  recursive but the list is flat.
