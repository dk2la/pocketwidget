import AppKit
import CoreServices
import Observation
import OSLog

/// "Notes" module: a user-chosen folder of Markdown files, Obsidian-style.
/// The store owns the folder scan, the open editor's buffer and a debounced
/// autosave. External edits are picked up by an FSEvents stream on the
/// folder (recursive, file-level) that triggers a stat-only rescan — a
/// directory kqueue would miss in-place content edits anyway.
@MainActor
@Observable
final class NotesStore {
    private(set) var notes: [NoteFile] = []
    private(set) var folderURL: URL
    private(set) var openNote: NoteFile?
    var editorText: String = ""
    var editorTitle: String = ""
    private(set) var isDirty = false
    private(set) var lastError: String?
    /// The Pocket trash, newest trashed first.
    private(set) var trashedNotes: [TrashedNote] = []
    /// The last delete (or group move), while its toast can still undo it.
    private(set) var pendingUndo: NotesUndo?
    /// The trash screen is up instead of the list.
    private(set) var isShowingTrash = false
    /// Folder paths (relative to the notes folder) the list shows collapsed.
    private(set) var collapsedGroups: Set<String> = []
    /// The list's selection mode. UI state, kept here so the panel header's
    /// "Select" and the list read the same value.
    var selection = NoteSelection()

    /// The list's groups: root notes, then one per folder holding notes.
    var sections: [NoteSection] { NoteSections.build(notes, in: folderURL) }
    /// The folder is read and watched only after `activate()` or a folder
    /// pick: the default one lives in Documents, which macOS guards with a
    /// prompt that must not land on top of the welcome tour.
    private(set) var isActive = false

    @ObservationIgnored private let log = Logger(subsystem: "com.dk2la.pocket", category: "notes")
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let systemTrash: any SystemTrash
    @ObservationIgnored private let trash: NotesTrash
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var watcher: NotesFolderWatcher?
    @ObservationIgnored private var openNoteLoadedMtime: Date?
    /// Buffer as last read from / written to disk. `editorChanged()` compares
    /// against it so programmatic loads never count as user edits.
    @ObservationIgnored private var savedText = ""
    @ObservationIgnored private var scanInFlight = false
    @ObservationIgnored private var rescanRequested = false
    @ObservationIgnored private var undoSerial = 0
    /// Bumped by every change Pocket makes to the folder itself. A walk
    /// that started before one is stale: it could bring back a note just
    /// moved, so it is dropped for a fresh walk.
    @ObservationIgnored private var localChanges = 0
    @ObservationIgnored private static let folderKey = "settings.notes.folder"
    @ObservationIgnored private static let lastPurgeKey = "notes.trash.lastPurge"
    /// Folders never worth walking: Obsidian internals, its trash, a Pocket
    /// trash left by a development build, JS deps. Hidden ones are skipped anyway; these are explicit.
    @ObservationIgnored nonisolated private static let skippedDirectories: Set<String> = [
        ".obsidian", ".trash", NotesTrash.legacyFolderName, "node_modules",
    ]
    @ObservationIgnored private static let conflictStamp = DateFormatter(format: "yyyy-MM-dd HH.mm")

    /// The app passes `.app` defaults; the others default to the real clock
    /// and the macOS Trash.
    init(
        defaults: UserDefaults = .standard,
        now: @escaping @MainActor () -> Date = { Date() },
        systemTrash: any SystemTrash = MacTrash(),
        trash: NotesTrash = .standard
    ) {
        self.defaults = defaults
        self.now = now
        self.systemTrash = systemTrash
        self.trash = trash
        if let stored = defaults.string(forKey: Self.folderKey) {
            folderURL = URL(fileURLWithPath: stored, isDirectory: true)
        } else {
            folderURL = FileManager.default
                .urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Pocket Notes", isDirectory: true)
        }
        log.info("folder=\(self.folderURL.path, privacy: .public)")
        loadCollapsedGroups()
    }

    func activate() {
        guard !isActive else { return }
        isActive = true
        rescan()
        startWatcher()
    }

    // MARK: - Folder

    func setFolder(_ url: URL) {
        // The demo folder is temporary; a choice made now would be lost.
        guard !isDemo else { return }
        flush()
        closeEditor()
        isShowingTrash = false
        pendingUndo = nil
        selection.clear()
        folderURL = url
        loadCollapsedGroups()
        defaults.set(url.path, forKey: Self.folderKey)
        log.info("folder -> \(url.path, privacy: .public)")
        isActive = true
        rescan()
        startWatcher()
    }

    /// Folder chooser. The widget is a non-activating panel; `activating`
    /// brings the app forward first so the chooser is not hidden behind
    /// other apps.
    func pickFolder(activating: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = folderURL
        if activating { NSApp.activate(ignoringOtherApps: true) }
        let yield = PanelHold.shared.beginYield()
        defer { PanelHold.shared.end(yield) }
        if panel.runModal() == .OK, let url = panel.url {
            setFolder(url)
        }
    }

    // MARK: - Demo mode

    /// Points the module at a scripted folder without remembering it; the
    /// real folder comes back on exit.
    private(set) var isDemo = false
    @ObservationIgnored private var parkedFolderURL: URL?

    func enterDemo(folder url: URL) {
        guard !isDemo else { return }
        isDemo = true
        parkedFolderURL = folderURL
        switchFolder(to: url)
    }

    func exitDemo() {
        guard isDemo, let parkedFolderURL else { return }
        isDemo = false
        self.parkedFolderURL = nil
        switchFolder(to: parkedFolderURL)
    }

    private func switchFolder(to url: URL) {
        flush()
        closeEditor()
        isShowingTrash = false
        pendingUndo = nil
        folderURL = url
        loadCollapsedGroups()
        notes = []
        trashedNotes = []
        // Back from the demo before the real folder was ever opened.
        guard isActive || isDemo else {
            watcher?.stop()
            watcher = nil
            return
        }
        rescan()
        startWatcher()
    }

    /// Creates the folder lazily — only when the first write needs it.
    private func ensureFolder() throws {
        try FileManager.default.createDirectory(
            at: folderURL,
            withIntermediateDirectories: true
        )
        // FSEvents never reports a path that was missing when the stream
        // was created: the watcher waits for the folder to exist.
        if watcher == nil {
            startWatcher()
        }
    }

    /// Replaces the FSEvents stream with one on the current folder. The old
    /// stream stops on release. No folder yet: `ensureFolder` retries.
    private func startWatcher() {
        watcher?.stop()
        watcher = nil
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folderURL.path, isDirectory: &isDirectory),
              isDirectory.boolValue
        else { return }
        watcher = NotesFolderWatcher(folder: folderURL) { [weak self] in
            self?.rescan()
        }
        if watcher == nil {
            log.error("fsevents stream failed for \(self.folderURL.path, privacy: .public)")
        }
    }

    // MARK: - Scan

    /// Kicks off a recursive walk off the main actor; the result lands in
    /// `applyScan`. Overlapping requests collapse into one follow-up walk.
    /// Called on every FSEvents burst, including the ones our own writes
    /// raise — `reloadOpenNoteIfChangedExternally` tells those apart by
    /// mtime, which `flush` refreshes right after writing.
    func rescan() {
        guard !scanInFlight else {
            rescanRequested = true
            return
        }
        scanInFlight = true
        rescanRequested = false
        trash.adoptLegacyTrash(in: folderURL)
        let folder = folderURL
        let changes = localChanges
        let trash = trash
        Task.detached(priority: .utility) { [weak self] in
            let scanned = Self.scanFolder(folder)
            let trashed = trash.scan(notesFolder: folder)
            await self?.applyScan(scanned, trashed: trashed, for: folder, changes: changes)
        }
    }

    /// "A, B" for an error that names notes.
    static func titles(_ titles: [String]) -> String {
        titles.joined(separator: ", ")
    }

    /// Scans now and returns once the result is applied: what `rescan` does
    /// on its own schedule, for callers that need the result (tests, the
    /// trash after a batch).
    func reload() async {
        trash.adoptLegacyTrash(in: folderURL)
        while true {
            let folder = folderURL
            let changes = localChanges
            let trash = trash
            let (scanned, trashed) = await Task.detached(priority: .utility) {
                (Self.scanFolder(folder), trash.scan(notesFolder: folder))
            }.value
            guard folder == folderURL else { return }
            if changes == localChanges {
                apply(scanned, trashed: trashed)
                return
            }
        }
    }

    private func applyScan(_ scanned: [NoteFile], trashed: [TrashedNote], for folder: URL, changes: Int) {
        scanInFlight = false
        defer {
            if rescanRequested {
                rescan()
            }
        }
        // A folder switch raced the walk: its result is for the old root.
        guard folder == folderURL else { return }
        guard changes == localChanges else {
            rescanRequested = true
            return
        }
        apply(scanned, trashed: trashed)
    }

    /// Call after Pocket moved, renamed or created a file.
    fileprivate func noteLocalChange() {
        localChanges += 1
    }

    private func apply(_ scanned: [NoteFile], trashed: [TrashedNote]) {
        if scanned != notes {
            notes = scanned
            log.debug("scan notes=\(scanned.count, privacy: .public)")
        }
        if trashed != trashedNotes {
            trashedNotes = trashed
        }
        reloadOpenNoteIfChangedExternally()
        purgeTrashIfDue()
    }

    /// Recursive .md walk, sorted by mtime desc. Runs off the main actor.
    nonisolated private static func scanFolder(_ folder: URL) -> [NoteFile] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isDirectoryKey]
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var scanned: [NoteFile] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: keys)
            if values?.isDirectory == true {
                if skippedDirectories.contains(url.lastPathComponent) {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard url.pathExtension.lowercased() == "md" else { continue }
            scanned.append(NoteFile(url: url, modifiedAt: values?.contentModificationDate ?? .distantPast))
        }
        scanned.sort { $0.modifiedAt > $1.modifiedAt }
        return scanned
    }

    private func reloadOpenNoteIfChangedExternally() {
        guard let open = openNote,
              let diskMtime = Self.mtime(open.url),
              let loaded = openNoteLoadedMtime,
              diskMtime > loaded
        else { return }
        if isDirty {
            divertLocalEdits(of: open, diskMtime: diskMtime)
            return
        }
        savedText = Self.read(open.url)
        editorText = savedText
        openNoteLoadedMtime = diskMtime
        log.info("reloaded external edit of \(open.title, privacy: .public)")
    }

    /// Concurrent edit: the disk version wins, the local buffer goes to a
    /// sibling "<title> (conflict <stamp>).md" so nothing is lost either way.
    private func divertLocalEdits(of note: NoteFile, diskMtime: Date) {
        let stamp = Self.conflictStamp.string(from: now())
        let target = NoteNaming.uniqueURL(
            title: "\(note.title) (conflict \(stamp))",
            in: note.url.deletingLastPathComponent()
        )
        do {
            try editorText.write(to: target, atomically: true, encoding: .utf8)
        } catch {
            // Keep the buffer dirty: the next flush retries the diversion.
            lastError = error.localizedDescription
            log.error("conflict copy failed: \(error, privacy: .public)")
            return
        }
        let conflictTitle = target.deletingPathExtension().lastPathComponent
        saveTask?.cancel()
        savedText = Self.read(note.url)
        editorText = savedText
        openNoteLoadedMtime = diskMtime
        isDirty = false
        lastError = "Edited elsewhere — your version was saved as “\(conflictTitle)”"
        log.info("conflict on \(note.title, privacy: .public) -> \(conflictTitle, privacy: .public)")
        rescan()
    }

    /// Straight from the file system: `URL` resource values are cached per
    /// instance, so a URL read before our own write would report the old
    /// date and make that write look like an external edit.
    nonisolated private static func mtime(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    private static func read(_ url: URL) -> String {
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            return text
        }
        if let data = try? Data(contentsOf: url),
           let text = String(data: data, encoding: .isoLatin1) {
            return text
        }
        return ""
    }

    // MARK: - Editing

    func open(_ note: NoteFile) {
        flush()
        openNote = note
        editorTitle = note.title
        savedText = Self.read(note.url)
        editorText = savedText
        openNoteLoadedMtime = Self.mtime(note.url)
        isDirty = false
        lastError = nil
    }

    func closeEditor() {
        flush()
        resetEditor()
    }

    private func resetEditor() {
        openNote = nil
        savedText = ""
        editorText = ""
        editorTitle = ""
        isDirty = false
        openNoteLoadedMtime = nil
    }

    /// Call on every editor keystroke: marks dirty and re-arms the 1s
    /// autosave. A buffer equal to the saved text (programmatic load, undo
    /// back to the saved state) is not an edit.
    func editorChanged() {
        guard editorText != savedText else {
            saveTask?.cancel()
            isDirty = false
            return
        }
        isDirty = true
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Writes the buffer if dirty. Safe to over-call. Never overwrites a
    /// version that changed on disk since it was read.
    func flush() {
        saveTask?.cancel()
        guard isDirty, let note = openNote else { return }
        if let diskMtime = Self.mtime(note.url),
           let loaded = openNoteLoadedMtime,
           diskMtime > loaded {
            divertLocalEdits(of: note, diskMtime: diskMtime)
            return
        }
        do {
            try ensureFolder()
            try editorText.write(to: note.url, atomically: true, encoding: .utf8)
            savedText = editorText
            // Re-read the mtime now so the FSEvents-driven rescan that follows
            // sees disk == loaded and does not treat our write as external.
            openNoteLoadedMtime = Self.mtime(note.url)
            isDirty = false
            lastError = nil
            rescan()
        } catch {
            lastError = error.localizedDescription
            log.error("save failed: \(error, privacy: .public)")
        }
    }

    /// Renames the file when the title field is committed. The note stays
    /// in its own (possibly nested) folder.
    func commitTitle() {
        guard let note = openNote else { return }
        let sanitized = NoteNaming.sanitize(editorTitle)
        guard sanitized != note.title else {
            editorTitle = note.title
            return
        }
        flush()
        let target = NoteNaming.uniqueURL(title: sanitized, in: note.url.deletingLastPathComponent())
        do {
            try FileManager.default.moveItem(at: note.url, to: target)
            let renamed = NoteFile(url: target, modifiedAt: note.modifiedAt)
            noteLocalChange()
            openNote = renamed
            editorTitle = renamed.title
            // The scan is async; the list shows the new name right away.
            if let index = notes.firstIndex(where: { $0.id == note.id }) {
                notes[index] = renamed
            }
            log.info("renamed \(note.title, privacy: .public) -> \(renamed.title, privacy: .public)")
            rescan()
        } catch {
            lastError = error.localizedDescription
            editorTitle = note.title
            log.error("rename failed: \(error, privacy: .public)")
        }
    }

    // MARK: - Actions

    func create() {
        do {
            try ensureFolder()
            let url = NoteNaming.uniqueURL(title: "Untitled", in: folderURL)
            try "".write(to: url, atomically: true, encoding: .utf8)
            // The scan is async; open the new note right away.
            let note = NoteFile(url: url, modifiedAt: Self.mtime(url) ?? Date())
            noteLocalChange()
            notes.insert(note, at: 0)
            open(note)
            rescan()
            log.info("created \(url.lastPathComponent, privacy: .public)")
        } catch {
            lastError = error.localizedDescription
            log.error("create failed: \(error, privacy: .public)")
        }
    }

    func quickCapture(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try ensureFolder()
            let url = NoteNaming.uniqueURL(
                title: NoteNaming.captureName(from: trimmed),
                in: folderURL
            )
            try (trimmed + "\n").write(to: url, atomically: true, encoding: .utf8)
            rescan()
            log.info("captured \(url.lastPathComponent, privacy: .public)")
        } catch {
            lastError = error.localizedDescription
            log.error("capture failed: \(error, privacy: .public)")
        }
    }

    /// Moves notes to the Pocket trash, as one undoable step. The ones
    /// that could not move stay and are named in `lastError`.
    func delete(_ batch: [NoteFile]) {
        guard !batch.isEmpty else { return }
        // Typed text goes along to the trash, so undo brings it back.
        if let open = openNote, batch.contains(where: { $0.id == open.id }) {
            flush()
        }
        var moves: [NotesUndo.Move] = []
        var failed: [NoteFile] = []
        for note in batch {
            do {
                let target = try trash.moveIn(note.url)
                moves.append(NotesUndo.Move(from: note.url, to: target))
            } catch {
                failed.append(note)
                log.error("trash failed for \(note.title, privacy: .public): \(error, privacy: .public)")
            }
        }
        if !moves.isEmpty {
            let gone = Set(moves.map(\.from.path))
            if let open = openNote, gone.contains(open.url.path) {
                saveTask?.cancel()
                resetEditor()
            }
            notes.removeAll { gone.contains($0.url.path) }
            offerUndo(.trashed, moves: moves)
            lastError = nil
            refreshTrash()
            rescan()
            log.info("trashed \(moves.count, privacy: .public) note(s)")
        }
        if !failed.isEmpty {
            lastError = L10n.f(.notesDeleteFailed, Self.titles(failed.map(\.title)))
        }
    }

    func delete(_ note: NoteFile) {
        delete([note])
    }

    /// The editor's Delete: acts on the note the editor shows now, after a
    /// pending title rename and the body autosave. A rename changes the
    /// note's id (its path), so a note captured before the commit is stale.
    func deleteOpenNote() {
        guard openNote != nil else { return }
        commitTitle()
        flush()
        guard let note = openNote else { return }
        delete([note])
    }
}

// MARK: - Trash and undo

extension NotesStore {
    func showTrash() {
        closeEditor()
        selection.clear()
        isShowingTrash = true
    }

    func closeTrash() {
        isShowingTrash = false
    }

    /// Opens the trash folder in Finder: the way out whenever macOS still
    /// refuses the move to its Trash.
    func revealTrash() {
        guard FileManager.default.fileExists(atPath: trash.root.path) else { return }
        NSWorkspace.shared.open(trash.root)
    }

    /// Reverses the last delete or group move, back to the exact paths; a
    /// path taken since gets a free name.
    func undo() {
        guard let step = pendingUndo else { return }
        pendingUndo = nil
        var failures = 0
        for move in step.moves.reversed() {
            do {
                let back = try NotesTrash.move(move.to, to: move.from)
                followOpenNote(from: move.to, to: back)
            } catch {
                failures += 1
                log.error("undo failed: \(error, privacy: .public)")
            }
        }
        if let created = step.createdFolder {
            NotesTrash.removeIfEmpty(created)
        }
        trash.pruneEmptyFolders()
        lastError = failures == 0 ? nil : L10n.t(.notesUndoFailed)
        refreshTrash()
        rescan()
    }

    /// The toast timed out. A newer step keeps its own toast.
    func dismissUndo(_ step: NotesUndo) {
        if pendingUndo?.serial == step.serial {
            pendingUndo = nil
        }
    }

    /// Back to the folder it was deleted from, recreated if missing.
    func restore(_ item: TrashedNote) {
        // The toast's step may point at this very file: it is moving on.
        pendingUndo = nil
        do {
            try trash.restore(item)
            lastError = nil
        } catch {
            lastError = L10n.f(.notesRestoreFailed, item.title)
            log.error("restore failed: \(error, privacy: .public)")
        }
        afterTrashChange()
    }

    /// To the macOS Trash: gone from Pocket, still in Finder.
    func deleteForever(_ item: TrashedNote) {
        pendingUndo = nil
        lastError = sendToSystemTrash([item]).isEmpty ? nil : L10n.f(.notesSystemTrashFailed, item.title)
        afterTrashChange()
    }

    func emptyTrash() {
        pendingUndo = nil
        let failed = sendToSystemTrash(trashedNotes)
        lastError = failed.isEmpty ? nil : L10n.f(.notesSystemTrashFailed, Self.titles(failed.map(\.title)))
        afterTrashChange()
    }

    /// Notes trashed `NotesTrash.retention` ago or earlier go on to the
    /// macOS Trash. At most once a day, counted on the injected clock.
    fileprivate func purgeTrashIfDue() {
        let now = now()
        if let last = defaults.object(forKey: Self.lastPurgeKey) as? Date,
           now.timeIntervalSince(last) < 86_400 {
            return
        }
        defaults.set(now, forKey: Self.lastPurgeKey)
        // Every notes folder's trashed notes, not only the current one's.
        let due = trash.scan(notesFolder: nil).filter { now.timeIntervalSince($0.trashedAt) >= NotesTrash.retention }
        guard !due.isEmpty else { return }
        let failed = sendToSystemTrash(due)
        log.info("purged \(due.count - failed.count, privacy: .public) trashed note(s)")
        afterTrashChange()
    }

    /// The items that could not go.
    private func sendToSystemTrash(_ items: [TrashedNote]) -> [TrashedNote] {
        items.filter { item in
            do {
                try systemTrash.moveToTrash(item.url)
                return false
            } catch {
                log.error("system trash failed: \(error, privacy: .public)")
                return true
            }
        }
    }

    private func afterTrashChange() {
        trash.pruneEmptyFolders()
        refreshTrash()
        rescan()
    }

    fileprivate func refreshTrash() {
        noteLocalChange()
        trashedNotes = trash.scan(notesFolder: folderURL)
    }

    fileprivate func offerUndo(_ kind: NotesUndo.Kind, moves: [NotesUndo.Move], createdFolder: URL? = nil) {
        undoSerial += 1
        pendingUndo = NotesUndo(kind: kind, moves: moves, serial: undoSerial, createdFolder: createdFolder)
    }

    /// The open note was moved: the editor stays on it at its new path.
    fileprivate func followOpenNote(from old: URL, to new: URL) {
        guard let open = openNote, open.url.path == old.path else { return }
        openNote = NoteFile(url: new, modifiedAt: open.modifiedAt)
        editorTitle = openNote?.title ?? editorTitle
    }
}

// MARK: - Groups

extension NotesStore {
    func isCollapsed(_ path: String) -> Bool {
        collapsedGroups.contains(path)
    }

    /// Remembered per notes folder, so another folder keeps its own layout.
    func toggleCollapsed(_ path: String) {
        if collapsedGroups.contains(path) {
            collapsedGroups.remove(path)
        } else {
            collapsedGroups.insert(path)
        }
        defaults.set(collapsedGroups.sorted(), forKey: collapsedKey)
    }

    /// Moves notes into a new subfolder of the notes folder, as one
    /// undoable step. A taken folder name gets a free variant ("New group
    /// 2"), so grouping never merges into an existing folder; a taken file
    /// name inside gets a free one too.
    func group(_ batch: [NoteFile], named name: String) {
        guard !batch.isEmpty else { return }
        if let open = openNote, batch.contains(where: { $0.id == open.id }) {
            flush()
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = NoteNaming.sanitize(trimmed.isEmpty ? L10n.t(.notesNewGroup) : trimmed)
        let target = NoteNaming.uniqueFolderURL(named: base, in: folderURL)
        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        } catch {
            lastError = error.localizedDescription
            log.error("group folder failed: \(error, privacy: .public)")
            return
        }
        var moves: [NotesUndo.Move] = []
        var failed: [NoteFile] = []
        for note in batch {
            do {
                let moved = try NotesTrash.move(note.url, to: target.appendingPathComponent(note.url.lastPathComponent))
                moves.append(NotesUndo.Move(from: note.url, to: moved))
                followOpenNote(from: note.url, to: moved)
                if let index = notes.firstIndex(where: { $0.id == note.id }) {
                    notes[index] = NoteFile(url: moved, modifiedAt: note.modifiedAt)
                }
            } catch {
                failed.append(note)
                log.error("group move failed for \(note.title, privacy: .public): \(error, privacy: .public)")
            }
        }
        if moves.isEmpty {
            NotesTrash.removeIfEmpty(target)
        } else {
            noteLocalChange()
            offerUndo(.grouped, moves: moves, createdFolder: target)
            rescan()
        }
        lastError = failed.isEmpty ? nil : L10n.f(.notesGroupFailed, failed.map(\.title).joined(separator: ", "))
    }

    private var collapsedKey: String { "notes.collapsed." + folderURL.standardizedFileURL.path }

    fileprivate func loadCollapsedGroups() {
        collapsedGroups = Set(defaults.stringArray(forKey: collapsedKey) ?? [])
    }
}
