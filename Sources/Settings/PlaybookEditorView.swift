import AppKit
import os
import SwiftUI

/// Editor of a single playbook: name and icon on top, then the ordered list
/// of steps — one card each with its own fields, reorder and remove
/// controls — and an "Add step" menu. One editor for both places a playbook
/// is made: the Settings page and the Playbooks module's panel, which is
/// narrower and so gets the `panel` layout. It works on a draft; the store
/// changes only on Save and Delete.
struct PlaybookEditorView: View {
    /// How the editor is laid out for the place it is shown in.
    enum Layout {
        /// Settings: a wide page, labels beside the fields, actions in a
        /// row at the bottom.
        case page
        /// The module's panel, down to its smallest size: Back, Delete and Save
        /// pinned on top, everything else stacked in one scrolling column.
        case panel
    }

    var store: PlaybookStore
    var layout: Layout
    /// Called once the editor is finished with: saved, cancelled or deleted.
    let onDone: () -> Void

    @State private var draft: PlaybookDraft
    @State private var apps: [InstalledApp] = []
    @State private var shortcuts: [String] = []
    /// Re-read when the app comes back to front — the user may have just
    /// flipped the switch in System Settings.
    @State private var accessibilityTrusted = false
    /// The playbook, once its Delete was clicked and waits for the
    /// confirming click.
    @State private var confirmingDeleteID: UUID?

    /// `existing == nil` means "create new".
    init(store: PlaybookStore, existing: Playbook?, layout: Layout = .page, onDone: @escaping () -> Void) {
        self.store = store
        self.layout = layout
        self.onDone = onDone
        _draft = State(initialValue: PlaybookDraft(editing: existing))
    }

    private static let icons = [
        "bolt.fill", "hammer.fill", "film.fill", "gamecontroller.fill",
        "book.fill", "moon.zzz.fill", "cup.and.saucer.fill", "paintbrush.fill",
    ]

    private var isPanel: Bool { layout == .panel }

    var body: some View {
        VStack(spacing: 0) {
            if isPanel {
                panelBar
                    .padding(.bottom, 10)
            }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: isPanel ? 14 : 18) {
                    identitySection
                    stepsSection
                }
                // The panel already insets its module.
                .padding(isPanel ? 0 : 20)
            }
            if !isPanel {
                Hairline(color: Palette.hairline)
                actionRow
                    .padding(16)
            }
        }
        // Sized by the page or panel it fills, not by itself.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.panel)
        .task {
            apps = await AppCatalog.discover()
        }
        .task {
            shortcuts = await ShortcutsCatalog.shared.installedShortcuts()
        }
        .onAppear { accessibilityTrusted = WindowLayoutService.isTrusted }
        // An editor in the widget keeps its panel open: the cursor wanders
        // while typing, and granting access leads out to System Settings.
        // Unsaved input must not vanish with a panel that shut by itself;
        // the close button and the tabs still work. Settings switches the
        // layout live as its panel is resized.
        .holdsPanel(while: isPanel)
        .disarmsDelete($confirmingDeleteID)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityTrusted = WindowLayoutService.isTrusted
        }
    }

    // MARK: - Name + icon

    private var identitySection: some View {
        VStack(alignment: .leading, spacing: isPanel ? 8 : 10) {
            identityRow(.playName) {
                PaletteTextField(placeholder: L10n.t(.playName), text: $draft.playbook.name)
            }
            identityRow(.playIcon) { iconChoices }
        }
    }

    /// A field beside its label. The panel has no room for a label column:
    /// there the placeholder names the field.
    private func identityRow<Field: View>(_ label: L10nKey, @ViewBuilder _ field: () -> Field) -> some View {
        HStack(spacing: 12) {
            if !isPanel {
                InstrumentLabel(L10n.t(label), color: Palette.ink40)
                    .frame(width: 60, alignment: .leading)
            }
            field()
        }
    }

    /// One row of symbols. In the panel the tiles share its whole width.
    private var iconChoices: some View {
        HStack(spacing: 6) {
            ForEach(Self.icons, id: \.self) { icon in
                let isActive = draft.playbook.icon == icon
                Button {
                    draft.playbook.icon = icon
                } label: {
                    Image(systemName: icon)
                        .font(Theme.iconSmallFont)
                        .foregroundStyle(isActive ? Palette.accent : Palette.ink60)
                        .frame(minWidth: 22, maxWidth: isPanel ? .infinity : 30, minHeight: 26, maxHeight: 26)
                        .paletteTile(isActive: isActive)
                }
                .buttonStyle(PressableStyle())
            }
        }
    }

    // MARK: - Steps

    private var stepsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            InstrumentLabel(L10n.t(.playSteps), color: Palette.ink40)
            if draft.playbook.steps.isEmpty {
                Text(L10n.t(.playNoSteps))
                    .font(Theme.subFont)
                    .foregroundStyle(Palette.ink40)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
            }
            ForEach($draft.playbook.steps) { stepCard($0) }
            addStepMenu
                .padding(.top, 2)
        }
    }

    private var addStepMenu: some View {
        Menu {
            ForEach(PlaybookStep.Kind.allCases, id: \.self) { kind in
                Button {
                    draft.playbook.steps.append(kind.makeStep())
                } label: {
                    Label(kind.title, systemImage: kind.icon)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .semibold))
                Text(L10n.t(.playAddStep))
                    .font(Theme.subFont)
            }
            .foregroundStyle(Palette.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Palette.accentWash, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    // MARK: - Actions

    /// Panel layout: Back where the opened playbook has it, Save across
    /// from it. Both stay put while the fields scroll.
    private var panelBar: some View {
        HStack(spacing: 8) {
            // Back gives up its label while Delete shows one: all three do
            // not fit at the smallest panel size.
            ModuleButton(
                label: confirmingDeleteID == nil ? L10n.t(.playBack) : nil,
                systemName: "chevron.left",
                height: 28
            ) {
                onDone()
            }
            .help(L10n.t(.playBack))
            Spacer(minLength: 0)
            if !draft.isNew {
                PlaybookTrashButton(playbook: draft.playbook, armedID: $confirmingDeleteID, onDelete: delete)
            }
            ModuleButton(label: L10n.t(.calSave), kind: .accent, height: 28, enabled: draft.canSave) {
                save()
            }
        }
        .animation(Theme.stateSpring, value: confirmingDeleteID)
    }

    /// Page layout: everything in one row under the fields.
    private var actionRow: some View {
        HStack(spacing: 10) {
            if !draft.isNew {
                deleteButton
            }
            Spacer(minLength: 0)
            PaletteButton(L10n.t(.mailCancel), color: Palette.ink60) {
                onDone()
            }
            .keyboardShortcut(.cancelAction)
            PaletteButton(L10n.t(.calSave), filled: true) {
                save()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!draft.canSave)
            .opacity(draft.canSave ? 1 : 0.4)
        }
    }

    /// Delete asks first: the first click turns it into "Confirm delete"
    /// for a few seconds, the second one deletes.
    private var deleteButton: some View {
        PaletteButton(
            L10n.t(confirmingDeleteID == nil ? .calDelete : .calConfirmDelete),
            color: Theme.critical.opacity(0.9)
        ) {
            $confirmingDeleteID.confirmDelete(of: draft.playbook.id, delete)
        }
        .animation(Theme.stateSpring, value: confirmingDeleteID)
    }

    private func delete() {
        draft.delete(from: store)
        onDone()
    }

    private func save() {
        guard draft.save(to: store) else { return }
        onDone()
    }
}

// MARK: - Step card

private extension PlaybookEditorView {
    /// One step: kind label with move/remove controls on top, the kind's
    /// fields underneath. In the panel, rows that would not fit side by
    /// side stack.
    func stepCard(_ step: Binding<PlaybookStep>) -> some View {
        let (id, kind) = (step.wrappedValue.id, step.wrappedValue.kind)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: kind.icon)
                    .font(Theme.iconSmallFont)
                    .foregroundStyle(Palette.accent)
                    .frame(width: 18)
                Text(kind.title)
                    .font(Theme.bodyFont)
                    .fontWeight(.medium)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                control("chevron.up", enabled: id != draft.playbook.steps.first?.id) { draft.moveStep(id, by: -1) }
                control("chevron.down", enabled: id != draft.playbook.steps.last?.id) { draft.moveStep(id, by: 1) }
                control("xmark", enabled: true) { draft.playbook.steps.removeAll { $0.id == id } }
            }
            fields(of: step)
        }
        .padding(isPanel ? 10 : 12)
        .background(Palette.desk, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Palette.hairline, lineWidth: 1)
        )
    }

    func control(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Palette.ink60)
                .frame(width: 22, height: 22)
                .background(Palette.raised, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
    }

    @ViewBuilder
    func fields(of step: Binding<PlaybookStep>) -> some View {
        switch step.wrappedValue.kind {
        case .openApps:
            AppPickerView(apps: apps, selected: step.bundleIDs)
            layoutPicker(step.layout)
        case .closeOtherApps:
            EmptyView()
        case .runShortcut, .setFocus:
            shortcutPicker(step.shortcut)
        case .startTimer:
            HStack(spacing: 8) {
                PaletteTextField(placeholder: L10n.t(.playMinutes), text: step.minutesText)
                    .frame(width: 90)
                Text(L10n.t(.playMinutes).lowercased())
                    .font(Theme.subFont)
                    .foregroundStyle(Palette.ink40)
            }
        case .openURLs:
            urlsEditor(step.urlsText)
        }
    }

    // MARK: Layout

    func layoutPicker(_ layout: Binding<WindowLayout>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // In the panel the caption goes over the tiles, which share the
            // card's width there.
            let row = isPanel ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))
            row {
                HStack(spacing: 10) {
                    Text(L10n.t(.playLayout))
                        .foregroundStyle(Palette.ink60)
                    Spacer(minLength: 0)
                    Text(layout.wrappedValue.title)
                        .foregroundStyle(Palette.ink40)
                        .lineLimit(1)
                }
                .font(Theme.subFont)
                layoutTiles(layout)
            }
            if layout.wrappedValue != .none, !accessibilityTrusted {
                if isPanel {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            layoutHintIcon
                            layoutHintText
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        PaletteButton(L10n.t(.playGrantAccess), vPad: 4, action: grantAccess)
                    }
                } else {
                    HStack(spacing: 8) {
                        layoutHintIcon
                        layoutHintText
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 0)
                        PaletteButton(L10n.t(.playGrantAccess), action: grantAccess)
                    }
                }
            }
        }
    }

    func layoutTiles(_ layout: Binding<WindowLayout>) -> some View {
        HStack(spacing: 4) {
            ForEach(WindowLayout.allCases) { option in
                let isActive = layout.wrappedValue == option
                Button {
                    layout.wrappedValue = option
                } label: {
                    Image(systemName: option.icon)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isActive ? Palette.accent : Palette.ink60)
                        .frame(minWidth: 28, maxWidth: isPanel ? .infinity : 28, minHeight: 24, maxHeight: 24)
                        .paletteTile(isActive: isActive)
                }
                .buttonStyle(PressableStyle())
                .help(option.title)
            }
        }
    }

    var layoutHintIcon: some View {
        Image(systemName: "exclamationmark.triangle")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Theme.selection)
    }

    var layoutHintText: some View {
        Text(L10n.t(.playLayoutHint))
            .font(Theme.subFont)
            .foregroundStyle(Palette.ink60)
    }

    func grantAccess() {
        WindowLayoutService.requestAccess {
            accessibilityTrusted = true
        }
    }

    // MARK: Shortcut

    /// Menu over the installed shortcuts plus a free-text field — the CLI
    /// list can lag behind a shortcut created a moment ago.
    func shortcutPicker(_ name: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Menu {
                if shortcuts.isEmpty {
                    Text("—")
                }
                ForEach(shortcuts, id: \.self) { shortcut in
                    Button(shortcut) {
                        name.wrappedValue = shortcut
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(name.wrappedValue.isEmpty ? L10n.t(.playChooseShortcut) : name.wrappedValue)
                        .font(Theme.bodyFont)
                        .foregroundStyle(name.wrappedValue.isEmpty ? Palette.ink40 : Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Palette.ink40)
                }
                .inputBox()
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            PaletteTextField(placeholder: L10n.t(.playShortcutName), text: name)
        }
    }

    // MARK: URLs

    func urlsEditor(_ text: Binding<String>) -> some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: text)
                .font(Theme.bodyFont)
                .foregroundStyle(Palette.ink)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .frame(height: 84)
                .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            if text.wrappedValue.isEmpty {
                Text(L10n.t(.playURLsHint))
                    .font(Theme.bodyFont)
                    .foregroundStyle(Palette.ink40)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .allowsHitTesting(false)
            }
        }
    }
}

private extension Binding where Value == PlaybookStep {
    var minutesText: Binding<String> {
        Binding<String>(
            get: { wrappedValue.minutes > 0 ? String(wrappedValue.minutes) : "" },
            set: { wrappedValue.minutes = Int($0.filter(\.isNumber)) ?? 0 }
        )
    }

    /// Lines map straight to entries; empties survive while typing and
    /// are dropped on save.
    var urlsText: Binding<String> {
        Binding<String>(
            get: { wrappedValue.urls.joined(separator: "\n") },
            set: { wrappedValue.urls = $0.components(separatedBy: "\n") }
        )
    }
}

// MARK: - Shared controls

/// Plain text field in the settings "input box" look.
private struct PaletteTextField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(Theme.bodyFont)
            .foregroundStyle(Palette.ink)
            .inputBox()
    }
}

private extension View {
    func inputBox() -> some View {
        padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

extension View {
    /// Keeps the open panel from closing by itself while `active`, for as
    /// long as this view is on screen.
    func holdsPanel(while active: Bool) -> some View {
        modifier(PanelHolder(active: active))
    }
}

private struct PanelHolder: ViewModifier {
    let active: Bool
    /// Begin and end must pair up even when the view goes away in the same
    /// update that ends `active`.
    @State private var isHolding = false

    func body(content: Content) -> some View {
        content
            .onAppear { hold(active) }
            .onChange(of: active) { _, active in hold(active) }
            .onDisappear { hold(false) }
    }

    private func hold(_ hold: Bool) {
        guard hold != isHolding else { return }
        isHolding = hold
        if hold { PanelHold.shared.begin() } else { PanelHold.shared.end() }
    }
}

/// Multi-select app picker: search, source filter chips, the list with
/// chosen apps floated to the top, and a bundle-ID escape hatch for
/// anything Spotlight cannot see.
private struct AppPickerView: View {
    let apps: [InstalledApp]
    @Binding var selected: [String]

    @State private var filter = ""
    @State private var manualBundleID = ""
    /// Empty means "no source filter" — show everything.
    @State private var sources: Set<AppSource> = []

    var body: some View {
        let shown = filtered
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.ink40)
                TextField(L10n.t(.playSearchApps), text: $filter)
                    .textFieldStyle(.plain)
                    .font(Theme.bodyFont)
                    .foregroundStyle(Palette.ink)
            }
            .inputBox()
            sourceChips
            if apps.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("…")
                        .font(Theme.subFont)
                        .foregroundStyle(Palette.ink40)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 20)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(shown) { app in
                            row(app)
                        }
                    }
                    .padding(4)
                }
                .frame(height: 150)
                .background(Palette.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text("\(shown.count) / \(apps.count) · " + L10n.f(.playSelectedCount, selected.count))
                    .font(Theme.subFont)
                    .foregroundStyle(Palette.ink40)
                    .lineLimit(1)
            }
            HStack(spacing: 8) {
                PaletteTextField(placeholder: L10n.t(.playAddBundleID), text: $manualBundleID)
                    .onSubmit(addManual)
                Button(action: addManual) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                        .frame(width: 26, height: 26)
                        .background(Palette.accentWash, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .disabled(manualBundleID.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    /// One row where it fits (Settings), two in the narrow panel.
    private var sourceChips: some View {
        let all = AppSource.allCases
        let half = (all.count + 1) / 2
        return ViewThatFits(in: .horizontal) {
            chipRow(all)
            VStack(alignment: .leading, spacing: 6) {
                chipRow(Array(all.prefix(half)))
                chipRow(Array(all.dropFirst(half)))
            }
        }
    }

    private func chipRow(_ shown: [AppSource]) -> some View {
        HStack(spacing: 6) {
            ForEach(shown) { source in
                let isOn = sources.contains(source)
                Button {
                    sources.formSymmetricDifference([source])
                } label: {
                    Text(source.rawValue)
                        .font(Theme.captionFont)
                        .lineLimit(1)
                        .foregroundStyle(isOn ? Palette.accent : Palette.ink60)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(isOn ? Palette.accentWash : Palette.raised, in: Capsule())
                        .overlay(Capsule().stroke(isOn ? Palette.accent.opacity(0.5) : Color.clear, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressableStyle())
            }
            Spacer(minLength: 0)
        }
    }

    /// In the catalog's order, with the selected apps floated to the top so
    /// choices stay visible.
    private var filtered: [InstalledApp] {
        let matching = apps.filter {
            (sources.isEmpty || sources.contains($0.source))
                && (filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter))
        }
        let chosen = Set(selected)
        return matching.filter { chosen.contains($0.id) } + matching.filter { !chosen.contains($0.id) }
    }

    private func row(_ app: InstalledApp) -> some View {
        let isSelected = selected.contains(app.id)
        return Button {
            if isSelected {
                selected.removeAll { $0 == app.id }
            } else {
                selected.append(app.id)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12))
                    .foregroundStyle(isSelected ? Palette.accent : Palette.ink40)
                if let icon = AppVisuals.icon(for: app.id) {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 16, height: 16)
                }
                Text(app.name)
                    .font(Theme.bodyFont)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func addManual() {
        let trimmed = manualBundleID.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        if !selected.contains(trimmed) {
            selected.append(trimmed)
        }
        manualBundleID = ""
    }
}

struct InstalledApp: Identifiable, Equatable, Sendable {
    let id: String // bundle ID
    let name: String
    let source: AppSource
}

/// Where an app lives — the noise filter: user-facing apps sit in
/// /Applications and ~/Applications, preinstalled and vendor bundles
/// elsewhere.
enum AppSource: String, CaseIterable, Identifiable, Sendable {
    case applications = "Applications"
    case user = "~/Applications"
    case system = "System"
    case other = "Other"

    var id: Self { self }

    static func categorize(path: String, home: String) -> AppSource {
        if path.hasPrefix("\(home)/Applications/") { return .user }
        if path.hasPrefix("/Applications/") { return .applications }
        if path.hasPrefix("/System/") || path.hasPrefix("/Library/Apple/") { return .system }
        return .other
    }
}

/// Finds every installed application the way Launchpad does — via Spotlight —
/// with a directory scan as fallback for machines with indexing disabled.
enum AppCatalog {
    static func discover() async -> [InstalledApp] {
        var byBundleID: [String: (app: InstalledApp, path: String)] = [:]
        let home = FileManager.default.homeDirectoryForCurrentUser.path

        func register(path: String) {
            guard path.hasSuffix(".app"),
                  !path.contains(".app/"),               // helpers inside bundles
                  !path.contains("/Library/Developer/"), // simulators, previews
                  !path.hasPrefix("/Volumes/")
            else { return }
            guard let bundleID = bundleID(at: path) else { return }
            let name = FileManager.default.displayName(atPath: path)
                .replacingOccurrences(of: ".app", with: "")
            // Prefer the /Applications copy when duplicates exist.
            if let existing = byBundleID[bundleID],
               existing.path.hasPrefix("/Applications"), !path.hasPrefix("/Applications") {
                return
            }
            byBundleID[bundleID] = (
                InstalledApp(
                    id: bundleID,
                    name: name,
                    source: AppSource.categorize(path: path, home: home)
                ),
                path
            )
        }

        let spotlight = await Process.outputLines("/usr/bin/mdfind", ["kMDItemContentTypeTree == 'com.apple.application-bundle'"])
        (spotlight + directoryScanPaths(home: home)).forEach(register)

        return byBundleID.values.map(\.app).sorted { $0.name < $1.name }
    }

    /// Remembered by path. `Bundle(path:)` would do the same, but keeps the
    /// whole bundle of every app it was asked about.
    private static let bundleIDs = OSAllocatedUnfairLock(initialState: [String: String]())

    private static func bundleID(at path: String) -> String? {
        if let known = bundleIDs.withLock({ $0[path] }) { return known }
        let info = CFBundleCopyInfoDictionaryForURL(URL(fileURLWithPath: path) as CFURL) as? [String: Any]
        guard let bundleID = info?[kCFBundleIdentifierKey as String] as? String else { return nil }
        bundleIDs.withLock { $0[path] = bundleID }
        return bundleID
    }

    /// One level deep over the standard locations — enough to catch
    /// /Applications subfolders and ~/Applications when Spotlight is off.
    private static func directoryScanPaths(home: String) -> [String] {
        func entries(_ folder: String) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).map { "\(folder)/\($0)" }
        }
        return ["/Applications", "/System/Applications", "/System/Applications/Utilities", "\(home)/Applications"]
            .flatMap(entries)
            // Vendor subfolders like /Applications/Utilities.
            .flatMap { $0.hasSuffix(".app") ? [$0] : entries($0) }
    }
}
