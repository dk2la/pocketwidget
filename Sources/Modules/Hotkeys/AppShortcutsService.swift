import AppKit
import UniformTypeIdentifiers
import Observation
import OSLog

/// Shortcuts of the app being worked in, for the "Hotkeys" module. Follows
/// the frontmost app (or one the user holds), reads its menu bar once per
/// app version and keeps that on disk; pins, tags and the user's own
/// shortcuts live beside it, per bundle id.
///
/// Watching the frontmost app is a workspace notification — free. The menu
/// read is the only real cost, so it runs only while the module is on
/// screen and only when nothing is cached.
@MainActor
@Observable
final class AppShortcutsService {
    final class TargetApp {
        let bundleID: String
        let name: String
        private let url: URL?
        private let running: NSRunningApplication?
        /// Fetched when first drawn, not on every app switch. An app that has
        /// quit since has no icon of its own any more, its bundle does.
        private(set) lazy var icon = running?.icon ?? url.map { NSWorkspace.shared.icon(forFile: $0.path) }

        init(bundleID: String, name: String?, url: URL?, running: NSRunningApplication? = nil) {
            self.bundleID = bundleID
            self.name = name ?? bundleID
            self.url = url
            self.running = running
        }
    }

    /// One group of the list: the pinned shortcuts, the user's own, or a menu.
    struct ListSection: Identifiable {
        let id: String
        let title: String
        var isPinned = false
        var shortcuts: [AppShortcut]
    }

    private(set) var target: TargetApp?
    /// The user holds this app instead of following the frontmost one.
    private var heldBundleID: String?
    private(set) var isTrusted = WindowLayoutService.isTrusted
    /// Bundle id whose menu is being read right now.
    private var readingBundleID: String?
    var query = ""
    /// Takes the key presses while a shortcut is being recorded.
    private var keyMonitor: Any?

    @ObservationIgnored private var lastFrontmost: TargetApp?
    @ObservationIgnored private var observers = 0
    /// Read from disk when the module first opens.
    @ObservationIgnored private lazy var files = AppShortcutFiles()
    @ObservationIgnored private let log = Logger(subsystem: "com.dk2la.pocket", category: "hotkeys")

    @ObservationIgnored private static let heldAppKey = "hotkeys.heldApp"

    init() {
        if let frontmost = NSWorkspace.shared.frontmostApplication {
            lastFrontmost = Self.targetApp(for: frontmost)
        }
        heldBundleID = UserDefaults.app.string(forKey: Self.heldAppKey)
        updateTarget()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                self?.appActivated(app)
            }
        }
    }

    // MARK: - Visibility

    /// The module came on screen: re-check access, read what is missing.
    func beginObserving() {
        observers += 1
        isTrusted = WindowLayoutService.isTrusted
        readIfNeeded()
    }

    func endObserving() {
        observers = max(0, observers - 1)
    }

    private func appActivated(_ app: NSRunningApplication?) {
        // Coming back from System Settings is an activation too — the
        // moment access may have been granted.
        isTrusted = WindowLayoutService.isTrusted
        if let app, let next = Self.targetApp(for: app) {
            lastFrontmost = next
        }
        updateTarget()
        readIfNeeded()
    }

    // MARK: - Target app

    var isHoldingApp: Bool { heldBundleID != nil }

    func toggleHold() {
        heldBundleID = heldBundleID == nil ? target?.bundleID : nil
        UserDefaults.app.set(heldBundleID, forKey: Self.heldAppKey)
        updateTarget()
        readIfNeeded()
    }

    private func updateTarget() {
        if let heldBundleID {
            if target?.bundleID != heldBundleID {
                target = Self.targetApp(bundleID: heldBundleID)
            }
        } else if target?.bundleID != lastFrontmost?.bundleID {
            target = lastFrontmost
        }
    }

    /// Our own panel taking focus must not swap the list away.
    private static func targetApp(for app: NSRunningApplication) -> TargetApp? {
        guard let bundleID = app.bundleIdentifier, bundleID != Bundle.main.bundleIdentifier else { return nil }
        return TargetApp(bundleID: bundleID, name: app.localizedName, url: app.bundleURL, running: app)
    }

    /// A held app may not be running: name and icon come from its bundle.
    private static func targetApp(bundleID: String) -> TargetApp {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
           let app = targetApp(for: running) {
            return app
        }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        let name = url.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
        return TargetApp(bundleID: bundleID, name: name, url: url)
    }

    // MARK: - Reading

    var isReading: Bool { readingBundleID != nil && readingBundleID == target?.bundleID }

    var isTargetRunning: Bool {
        guard let target else { return false }
        return Self.runningApp(target.bundleID) != nil
    }

    /// Re-reads the target's menus even when cached — after the user rebinds
    /// keys in the app.
    func refresh() {
        readIfNeeded(force: true)
    }

    private func readIfNeeded(force: Bool = false) {
        guard observers > 0, isTrusted, readingBundleID == nil,
              let target, let app = Self.runningApp(target.bundleID) else { return }
        let version = Self.version(of: app)
        if !force, let snapshot, snapshot.appVersion == version { return }

        let bundleID = target.bundleID
        let pid = app.processIdentifier
        readingBundleID = bundleID
        Task {
            let started = Date()
            let shortcuts = await Task.detached(priority: .utility) {
                MenuShortcutReader.read(pid: pid)
            }.value
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            readingBundleID = nil
            if let shortcuts {
                log.info("read \(bundleID, privacy: .public): \(shortcuts.count, privacy: .public) shortcuts in \(elapsed, privacy: .public) ms")
                files.snapshots[bundleID] = MenuSnapshot(appVersion: version, readAt: Date(), shortcuts: shortcuts)
            } else {
                log.notice("read \(bundleID, privacy: .public) failed after \(elapsed, privacy: .public) ms")
            }
            // The user may have switched apps while this one was read.
            if bundleID != self.target?.bundleID { readIfNeeded() }
        }
    }

    private static func runningApp(_ bundleID: String) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first { !$0.isTerminated }
    }

    /// "19.1.3 (5)" — menus change between builds, so both parts count.
    private static func version(of app: NSRunningApplication) -> String {
        let info = app.bundleURL.flatMap { Bundle(url: $0)?.infoDictionary } ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? ""
        let build = info["CFBundleVersion"] as? String ?? ""
        return "\(short) (\(build))"
    }

    // MARK: - Shortcuts of the target

    var snapshot: MenuSnapshot? {
        target.flatMap { files.snapshots[$0.bundleID] }
    }

    private var targetPrefs: AppShortcutPrefs {
        target.flatMap { files.prefs[$0.bundleID] } ?? AppShortcutPrefs()
    }

    /// The app has a key preset format: import is offered.
    var supportsPresetImport: Bool { target?.bundleID == ResolveKeyPreset.bundleID }
    var hasImportedPreset: Bool { targetPrefs.imported != nil }

    /// The imported preset, else the built-in default set.
    var presetShortcuts: [AppShortcut] {
        targetPrefs.imported ?? (supportsPresetImport ? ResolveKeyPreset.builtIn : [])
    }

    /// How many shortcuts the target has, and those left after the search
    /// filter in list order: pinned, the user's own, then the app's by menu.
    func listing() -> (total: Int, sections: [ListSection]) {
        let prefs = targetPrefs
        let preset = presetShortcuts
        // Minus those the preset already lists (Resolve's app menu repeats
        // ⌘, and ⌘Q).
        let presetKeys = Set(preset.map(\.keys))
        let app = preset + (snapshot?.shortcuts ?? []).filter { !presetKeys.contains($0.keys) }
        let all = prefs.custom + app

        let query = query.trimmingCharacters(in: .whitespaces)
        // Pin order; pins whose item is gone are skipped.
        let pinned = prefs.pinned.compactMap { id in all.first { $0.id == id } }.filter { matches($0, query) }
        let pinnedIDs = Set(pinned.map(\.id))
        let isListed = { (shortcut: AppShortcut) in !pinnedIDs.contains(shortcut.id) && self.matches(shortcut, query) }

        var sections = [
            ListSection(id: "pinned", title: L10n.t(.keysPinned), isPinned: true, shortcuts: pinned),
            ListSection(id: "custom", title: L10n.t(.keysMine), shortcuts: prefs.custom.filter(isListed)),
        ]
        // By top-level menu, in menu bar order.
        for shortcut in app where isListed(shortcut) {
            let menu = shortcut.menuPath.first ?? ""
            let id = "menu:" + menu
            if let index = sections.lastIndex(where: { $0.id == id }) {
                sections[index].shortcuts.append(shortcut)
            } else {
                sections.append(ListSection(id: id, title: menu, shortcuts: [shortcut]))
            }
        }
        return (all.count, sections.filter { !$0.shortcuts.isEmpty })
    }

    /// Title, menu path and tags, ignoring case and accents.
    private func matches(_ shortcut: AppShortcut, _ query: String) -> Bool {
        query.isEmpty
            || shortcut.title.localizedStandardContains(query)
            || shortcut.menuPath.contains { $0.localizedStandardContains(query) }
            || tags(of: shortcut).contains { $0.localizedStandardContains(query) }
    }

    /// Asks for the app's exported preset and keeps it in place of the
    /// built-in set. False when the file is not that app's export.
    func importPreset() -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.plainText]
        NSApp.activate(ignoringOtherApps: true)
        let yield = PanelHold.shared.beginYield()
        defer { PanelHold.shared.end(yield) }
        guard panel.runModal() == .OK, let url = panel.url else { return true }
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              let shortcuts = ResolveKeyPreset.parse(text) else {
            log.notice("import \(url.lastPathComponent, privacy: .public): not a key preset")
            return false
        }
        log.info("imported \(shortcuts.count, privacy: .public) shortcuts from \(url.lastPathComponent, privacy: .public)")
        updatePrefs { $0.imported = shortcuts }
        return true
    }

    /// Drops the imported preset; the built-in set shows again.
    func useBuiltInPreset() {
        updatePrefs { $0.imported = nil }
    }

    func tags(of shortcut: AppShortcut) -> [String] {
        targetPrefs.tags[shortcut.id] ?? []
    }

    func togglePin(_ shortcut: AppShortcut) {
        updatePrefs { prefs in
            if let index = prefs.pinned.firstIndex(of: shortcut.id) {
                prefs.pinned.remove(at: index)
            } else {
                prefs.pinned.append(shortcut.id)
            }
        }
    }

    func setTags(_ tags: [String], of shortcut: AppShortcut) {
        updatePrefs { prefs in
            prefs.tags[shortcut.id] = tags.isEmpty ? nil : tags
        }
    }

    /// Adds a new custom shortcut, or replaces one with the same id.
    func saveCustom(_ shortcut: AppShortcut) {
        updatePrefs { prefs in
            if let index = prefs.custom.firstIndex(where: { $0.id == shortcut.id }) {
                prefs.custom[index] = shortcut
            } else {
                prefs.custom.append(shortcut)
            }
        }
    }

    func deleteCustom(_ shortcut: AppShortcut) {
        updatePrefs { prefs in
            prefs.custom.removeAll { $0.id == shortcut.id }
            prefs.pinned.removeAll { $0 == shortcut.id }
            prefs.tags[shortcut.id] = nil
        }
    }

    private func updatePrefs(_ change: (inout AppShortcutPrefs) -> Void) {
        guard let bundleID = target?.bundleID else { return }
        var current = targetPrefs
        change(&current)
        files.prefs[bundleID] = current.isEmpty ? nil : current
    }

    // MARK: - Recording

    /// Captures the next key press in our panel as a shortcut — any key, with
    /// or without modifiers, since app shortcuts are often bare letters.
    /// Esc alone cancels.
    func startRecording(_ completion: @escaping (KeyStroke) -> Void) {
        cancelRecording()
        keyMonitor = KeyCombo.monitorKeys { [weak self] combo in
            if let combo { completion(KeyStroke(modifiers: combo.modifiers, keyCode: combo.keyCode)) }
            self?.cancelRecording()
        }
    }

    var isRecording: Bool { keyMonitor != nil }

    func cancelRecording() {
        guard let keyMonitor else { return }
        NSEvent.removeMonitor(keyMonitor)
        self.keyMonitor = nil
    }
}

/// What the module keeps on disk, per bundle id. Every change is written.
@MainActor
@Observable
private final class AppShortcutFiles {
    /// The user's data — pins, tags, own shortcuts.
    var prefs: [String: AppShortcutPrefs] {
        didSet { Self.save(prefs, "hotkeys.json") }
    }
    /// Disposable: rebuilt from the apps' menus whenever it is missing.
    var snapshots: [String: MenuSnapshot] {
        didSet { Self.save(snapshots, "hotkeys-menus.json") }
    }

    init() {
        prefs = Self.load("hotkeys.json") ?? [:]
        snapshots = Self.load("hotkeys-menus.json") ?? [:]
    }

    private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Pocket", isDirectory: true)

    private static func load<T: Decodable>(_ name: String) -> T? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private static func save(_ value: some Encodable, _ name: String) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: folder.appendingPathComponent(name), options: .atomic)
        } catch {
            Logger(subsystem: "com.dk2la.pocket", category: "hotkeys")
                .error("failed to save \(name, privacy: .public): \(error, privacy: .public)")
        }
    }
}
