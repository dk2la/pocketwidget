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
    /// The folder is read and watched only after `activate()` or a folder
    /// pick: the default one lives in Documents, which macOS guards with a
    /// prompt that must not land on top of the welcome tour.
    private(set) var isActive = false

    @ObservationIgnored private let log = Logger(subsystem: "com.dk2la.pocket", category: "notes")
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let systemTrash: any SystemTrash
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var watcher: NotesFolderWatcher?
    @ObservationIgnored private var openNoteLoadedMtime: Date?
    /// Buffer as last read from / written to disk. `editorChanged()` compares
    /// against it so programmatic loads never count as user edits.
    @ObservationIgnored private var savedText = ""
    @ObservationIgnored private var scanInFlight = false
    @ObservationIgnored private var rescanRequested = false
    @ObservationIgnored private static let folderKey = "settings.notes.folder"
    /// Folders never worth walking: Obsidian internals, its trash, JS deps.
    @ObservationIgnored nonisolated private static let skippedDirectories: Set<String> = [".obsidian", ".trash", "node_modules"]
    @ObservationIgnored private static let conflictStamp = DateFormatter(format: "yyyy-MM-dd HH.mm")

    /// The app passes `.app` defaults; the others default to the real clock
    /// and the macOS Trash.
    init(
        defaults: UserDefaults = .standard,
        now: @escaping @MainActor () -> Date = { Date() },
        systemTrash: any SystemTrash = MacTrash()
    ) {
        self.defaults = defaults
        self.now = now
        self.systemTrash = systemTrash
        if let stored = defaults.string(forKey: Self.folderKey) {
            folderURL = URL(fileURLWithPath: stored, isDirectory: true)
        } else {
            folderURL = FileManager.default
                .urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Pocket Notes", isDirectory: true)
        }
        log.info("folder=\(self.folderURL.path, privacy: .public)")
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
        folderURL = url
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
        folderURL = url
        notes = []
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
        let folder = folderURL
        Task.detached(priority: .utility) { [weak self] in
            let scanned = Self.scanFolder(folder)
            await self?.applyScan(scanned, for: folder)
        }
    }

    /// Scans now and returns once the result is applied.
    func reload() async {
        let folder = folderURL
        let scanned = await Task.detached(priority: .utility) { Self.scanFolder(folder) }.value
        guard folder == folderURL else { return }
        if scanned != notes {
            notes = scanned
        }
        reloadOpenNoteIfChangedExternally()
    }

    private func applyScan(_ scanned: [NoteFile], for folder: URL) {
        scanInFlight = false
        defer {
            if rescanRequested {
                rescan()
            }
        }
        // A folder switch raced the walk: its result is for the old root.
        guard folder == folderURL else { return }
        if scanned != notes {
            notes = scanned
            log.debug("scan notes=\(scanned.count, privacy: .public)")
        }
        reloadOpenNoteIfChangedExternally()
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

    nonisolated private static func mtime(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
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
            openNote = renamed
            editorTitle = renamed.title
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

    /// Moves the file to the Trash — recoverable, Obsidian-friendly.
    func delete(_ note: NoteFile) {
        if openNote?.id == note.id {
            saveTask?.cancel()
            resetEditor()
        }
        do {
            try systemTrash.moveToTrash(note.url)
            rescan()
            log.info("trashed \(note.title, privacy: .public)")
        } catch {
            lastError = error.localizedDescription
            log.error("trash failed: \(error, privacy: .public)")
        }
    }
}

// MARK: - FSEvents

/// FSEvents stream on one folder (recursive, file-level). fseventsd already
/// coalesces on its side (`latency`); a second 300 ms debounce on the queue
/// turns an atomic save (temp file + rename) into a single rescan.
private final class NotesFolderWatcher {
    /// Handed to the C callback through the stream context. The stream
    /// retains it via the context callbacks, so it outlives any in-flight
    /// callback even after the watcher itself is gone.
    private final class Relay: @unchecked Sendable {
        let queue = DispatchQueue(label: "com.dk2la.pocket.notes.fsevents", qos: .utility)
        let onChange: @MainActor @Sendable () -> Void
        /// Only touched on `queue` (the stream's dispatch queue).
        var pending: DispatchWorkItem?

        init(onChange: @escaping @MainActor @Sendable () -> Void) {
            self.onChange = onChange
        }

        /// Runs on `queue`: re-arms the debounce, then hops to the main actor.
        func fire() {
            pending?.cancel()
            let onChange = self.onChange
            let item = DispatchWorkItem {
                Task { @MainActor in onChange() }
            }
            pending = item
            queue.asyncAfter(deadline: .now() + .milliseconds(300), execute: item)
        }

        func cancelPending() {
            queue.async { [self] in
                pending?.cancel()
                pending = nil
            }
        }
    }

    private let relay: Relay
    private var stream: FSEventStreamRef?

    /// Nil when the stream cannot be created or started.
    init?(folder: URL, onChange: @escaping @MainActor @Sendable () -> Void) {
        relay = Relay(onChange: onChange)
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(relay).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                return UnsafeRawPointer(Unmanaged<Relay>.fromOpaque(info).retain().toOpaque())
            },
            release: { info in
                guard let info else { return }
                Unmanaged<Relay>.fromOpaque(info).release()
            },
            copyDescription: nil
        )
        // Context-free: everything it needs travels through `info`.
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<Relay>.fromOpaque(info).takeUnretainedValue().fire()
        }
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagNoDefer
        )
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [folder.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.5,
            flags
        ) else { return nil }
        FSEventStreamSetDispatchQueue(stream, relay.queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return nil
        }
        self.stream = stream
    }

    deinit {
        stop()
    }

    /// Idempotent. After this no callback fires and no debounced rescan is
    /// still pending.
    func stop() {
        guard let stream else { return }
        self.stream = nil
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        relay.cancelPending()
    }
}
