import Foundation
import Observation
import OSLog

/// Persists playbooks as JSON in Application Support — user-editable data,
/// not preferences.
@MainActor
@Observable
final class PlaybookStore {
    private(set) var playbooks: [Playbook] = []

    @ObservationIgnored private let log = Logger(subsystem: "com.dk2la.pocket", category: "playbooks")

    /// The user's playbooks in Application Support.
    static let defaultFileURL: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support
            .appendingPathComponent("Pocket", isDirectory: true)
            .appendingPathComponent("playbooks.json")
    }()

    @ObservationIgnored private let fileURL: URL

    /// `fileURL` is where the playbooks live; tests pass a file of their own.
    init(fileURL: URL = PlaybookStore.defaultFileURL) {
        self.fileURL = fileURL
        load()
    }

    func add(_ playbook: Playbook) {
        playbooks.append(playbook)
        save()
    }

    func update(_ playbook: Playbook) {
        guard let index = playbooks.firstIndex(where: { $0.id == playbook.id }) else { return }
        playbooks[index] = playbook
        save()
    }

    func remove(_ playbook: Playbook) {
        playbooks.removeAll { $0.id == playbook.id }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else {
            // First launch: seed the one universally safe playbook.
            playbooks = [Playbook(name: "Clear", icon: "moon.zzz.fill", steps: [PlaybookStep(kind: .closeOtherApps)])]
            save()
            return
        }
        let decoder = JSONDecoder()
        do {
            playbooks = try decoder.decode([Playbook].self, from: data)
        } catch {
            // Pre-steps shape (flat fields): convert once and write the new
            // shape back so the file only ever migrates a single time.
            if let legacy = try? decoder.decode([LegacyPlaybook].self, from: data) {
                playbooks = legacy.map(\.migrated)
                log.info("migrated \(legacy.count, privacy: .public) playbook(s) to the step model")
                save()
            } else {
                log.error("failed to decode playbooks.json: \(error, privacy: .public)")
                quarantineCorruptFile()
            }
        }
    }

    /// Sets the unreadable file aside as "playbooks.corrupt-<timestamp>.json"
    /// so the next save never silently destroys the user's data.
    private func quarantineCorruptFile() {
        let stamp = DateFormatter(format: "yyyyMMdd-HHmmss").string(from: Date())
        let name = fileURL.deletingPathExtension().lastPathComponent
        let target = fileURL
            .deletingLastPathComponent()
            .appendingPathComponent("\(name).corrupt-\(stamp).json")
        do {
            try FileManager.default.moveItem(at: fileURL, to: target)
            log.error("moved unreadable playbooks.json to \(target.lastPathComponent, privacy: .public)")
        } catch {
            log.error("failed to quarantine playbooks.json: \(error, privacy: .public)")
        }
    }

    // MARK: - Demo mode

    /// The user's playbooks while scripted ones are shown; edits made on
    /// camera stay in memory and the user's file is untouched.
    @ObservationIgnored private var parked: [Playbook]?

    func enterDemo(playbooks demoPlaybooks: [Playbook]) {
        guard parked == nil else { return }
        parked = playbooks
        playbooks = demoPlaybooks
    }

    func exitDemo() {
        guard let parked else { return }
        playbooks = parked
        self.parked = nil
    }

    private func save() {
        guard parked == nil else { return }
        do {
            let directory = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(playbooks).write(to: fileURL, options: .atomic)
        } catch {
            log.error("failed to save playbooks.json: \(error, privacy: .public)")
        }
    }
}

/// The flat, pre-steps playbook: read only to migrate old files.
private struct LegacyPlaybook: Decodable {
    var id: UUID?
    var name: String
    var icon: String?
    var openBundleIDs: [String]?
    var closeOthers: Bool?
    var shortcutName: String?
    var timerMinutes: Int?

    /// Natural order of the old runner: close others → open apps →
    /// shortcut → timer.
    var migrated: Playbook {
        var steps: [PlaybookStep] = []
        if closeOthers == true {
            steps.append(PlaybookStep(kind: .closeOtherApps))
        }
        if let openBundleIDs, !openBundleIDs.isEmpty {
            steps.append(PlaybookStep(kind: .openApps, bundleIDs: openBundleIDs))
        }
        if let shortcutName, !shortcutName.isEmpty {
            steps.append(PlaybookStep(kind: .runShortcut, shortcut: shortcutName))
        }
        if let timerMinutes, timerMinutes > 0 {
            steps.append(PlaybookStep(kind: .startTimer, minutes: timerMinutes))
        }
        return Playbook(id: id ?? UUID(), name: name, icon: icon ?? "bolt.fill", steps: steps)
    }
}
