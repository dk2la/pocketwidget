import Foundation

/// One action of a playbook. Steps run in order; each carries its own id so
/// the editor can reorder and remove them without index juggling. A step
/// uses only the fields of its kind; the rest keep their defaults.
struct PlaybookStep: Equatable, Sendable, Identifiable {
    /// The discriminator stored in JSON and the label the editor shows.
    enum Kind: String, Codable, CaseIterable, Sendable {
        /// Launch the apps, then arrange their windows when `layout != .none`.
        case openApps
        /// Politely quit every regular app the playbook does not open itself.
        case closeOtherApps
        /// Run a Shortcuts shortcut by name.
        case runShortcut
        /// Switch Focus through a shortcut that sets it — macOS has no API.
        case setFocus
        /// Start the Timer module's countdown for this many minutes.
        case startTimer
        /// Open links in their default handlers.
        case openURLs

        private var spec: (icon: String, title: L10nKey) {
            switch self {
            case .openApps: ("macwindow.on.rectangle", .playStepOpenApps)
            case .closeOtherApps: ("xmark.rectangle", .playStepCloseOthers)
            case .runShortcut: ("square.2.layers.3d", .playStepShortcut)
            case .setFocus: ("moon.fill", .playStepFocus)
            case .startTimer: ("timer", .playStepTimer)
            case .openURLs: ("link", .playStepURLs)
            }
        }

        var icon: String { spec.icon }
        @MainActor var title: String { L10n.t(spec.title) }

        /// A fresh, empty step of this kind — what "Add step" inserts.
        func makeStep() -> PlaybookStep {
            PlaybookStep(kind: self, minutes: self == .startTimer ? 25 : 0)
        }
    }

    var id = UUID()
    let kind: Kind
    var bundleIDs: [String] = []
    var layout = WindowLayout.none
    /// The shortcut `runShortcut` and `setFocus` run.
    var shortcut = ""
    var minutes = 0
    var urls: [String] = []

    static func openApps(id: UUID, bundleIDs: [String], layout: WindowLayout) -> Self {
        Self(id: id, kind: .openApps, bundleIDs: bundleIDs, layout: layout)
    }

    static func startTimer(id: UUID, minutes: Int) -> Self {
        Self(id: id, kind: .startTimer, minutes: minutes)
    }

    static func openURLs(id: UUID, urls: [String]) -> Self {
        Self(id: id, kind: .openURLs, urls: urls)
    }
}

/// Flat object with a `kind` discriminator: {"kind":"openApps","id":…,
/// "bundleIDs":[…],"layout":"leftRight"}. Only the kind's own fields are
/// written, under explicit keys, so a rename never silently breaks saved
/// files.
extension PlaybookStep: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, id, bundleIDs, layout, name, shortcutName, minutes, urls
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(Kind.self, forKey: .kind)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        switch kind {
        case .openApps:
            bundleIDs = try container.decodeIfPresent([String].self, forKey: .bundleIDs) ?? []
            layout = try container.decodeIfPresent(WindowLayout.self, forKey: .layout) ?? .none
        case .closeOtherApps:
            break
        case .runShortcut:
            shortcut = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        case .setFocus:
            shortcut = try container.decodeIfPresent(String.self, forKey: .shortcutName) ?? ""
        case .startTimer:
            minutes = try container.decodeIfPresent(Int.self, forKey: .minutes) ?? 0
        case .openURLs:
            urls = try container.decodeIfPresent([String].self, forKey: .urls) ?? []
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(id, forKey: .id)
        switch kind {
        case .openApps:
            try container.encode(bundleIDs, forKey: .bundleIDs)
            try container.encode(layout, forKey: .layout)
        case .closeOtherApps:
            break
        case .runShortcut:
            try container.encode(shortcut, forKey: .name)
        case .setFocus:
            try container.encode(shortcut, forKey: .shortcutName)
        case .startTimer:
            try container.encode(minutes, forKey: .minutes)
        case .openURLs:
            try container.encode(urls, forKey: .urls)
        }
    }
}

/// A user-defined scenario: one tap runs an ordered list of steps —
/// close apps, open and arrange apps, switch Focus, start a timer, open
/// links.
struct Playbook: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name: String
    /// SF Symbol shown on the playbook button.
    var icon: String = "bolt.fill"
    var steps: [PlaybookStep] = []

    private enum CodingKeys: String, CodingKey {
        case id, name, icon, steps
    }

    // MARK: - Derived

    /// Every app the playbook opens, across all steps, in order.
    var appBundleIDs: [String] { steps.flatMap(\.bundleIDs) }

    /// One short English line per step — what the assistant reads out.
    /// English by design: the model reasons over it, the user does not.
    @MainActor
    var summaryLines: [String] {
        steps.map { step in
            switch step.kind {
            case .openApps:
                let names = step.bundleIDs.map { AppVisuals.name(for: $0) ?? $0 }
                var line = "opens \(names.count) app(s)"
                if !names.isEmpty { line += ": " + names.joined(separator: ", ") }
                if step.layout != .none { line += " (\(step.layout.englishName))" }
                return line
            case .closeOtherApps: return "closes other apps"
            case .runShortcut: return "runs shortcut \"\(step.shortcut)\""
            case .setFocus: return "sets Focus via shortcut \"\(step.shortcut)\""
            case .startTimer: return "starts a \(step.minutes)-minute timer"
            case .openURLs: return "opens \(step.urls.count) link(s)"
            }
        }
    }
}

extension WindowLayout {
    /// Fixed English name for logs and the assistant, independent of the
    /// interface language (`title` is the localized one).
    var englishName: String {
        switch self {
        case .none: "no layout"
        case .leftRight: "side by side"
        case .topBottom: "top and bottom"
        case .leftAndQuarters: "left + quarters"
        case .grid2x2: "2x2 grid"
        case .fullscreen: "fill the screen"
        }
    }
}

/// Outcome of a playbook run, for logging and the confirmation event.
struct PlaybookRunResult: Equatable, Sendable {
    var closed = 0
    var opened = 0
    var failures: [String] = []
}

extension Playbook {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decode(String.self, forKey: .name)
        icon = try container.decodeIfPresent(String.self, forKey: .icon) ?? "bolt.fill"
        // Required on purpose: a file without `steps` is the legacy shape
        // and must go through migration, not decode as an empty playbook.
        steps = try container.decode([PlaybookStep].self, forKey: .steps)
    }
}
