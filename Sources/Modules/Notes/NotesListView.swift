import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The notes list screen: the last edited note as a hero card, root notes,
/// then one collapsible group per folder; quick capture at the bottom, or
/// the selection action bar while selection mode is on.
struct NotesListView: View {
    var store: NotesStore
    var speech: SpeechCaptureService

    @State private var captureText = ""
    /// The group name while "Group" asks for one; nil otherwise.
    @State private var groupName: String?
    @FocusState private var groupNameFocused: Bool
    @State private var escapeMonitor: Any?

    private var selection: NoteSelection { store.selection }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NoteGroups(store: store).emptyScreen(when: store.notes.isEmpty) {
                ModuleEmptyScreen(label: L10n.t(.notesEmptyTitle), sublabel: L10n.t(.notesEmptySub))
            }
            NotesNotice(text: store.lastError)
            SpeechStatusRow(speech: speech)
            // Pinned right above the capture bar, with or without notes.
            if !selection.isActive {
                NotesTrashRow(store: store)
            }
            if selection.isActive {
                actionBar
                    .transition(.opacity)
            } else {
                NoteCaptureBar(text: $captureText, store: store, speech: speech)
                    .transition(.opacity)
            }
        }
        .animation(Theme.stateSpring, value: speech.isRecording)
        .animation(Theme.stateSpring, value: selection.isActive)
        .onAppear {
            // Opening the module is consent enough to read the folder.
            store.activate()
            updateEscapeMonitor(selection.isActive)
        }
        .onChange(of: store.notes) { _, notes in
            store.selection.prune(existing: Set(notes.map(\.id)))
        }
        .onChange(of: selection.isActive) { _, active in
            if !active { groupName = nil }
            updateEscapeMonitor(active)
        }
        .onChange(of: selection.isEmpty) { _, empty in
            // Nothing left to group, e.g. a rescan dropped the picks.
            if empty { groupName = nil }
        }
        .onDisappear { updateEscapeMonitor(false) }
    }

    // MARK: - Selection

    private var selectedNotes: [NoteFile] {
        store.notes.filter { selection.contains($0.id) }
    }

    private func finishSelection() {
        groupName = nil
        withAnimation(Theme.stateSpring) { store.selection.clear() }
    }

    /// Esc leaves the name field first, then the mode. A local monitor,
    /// since nothing in the list holds focus for `onExitCommand`.
    private func updateEscapeMonitor(_ active: Bool) {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
        guard active else { return }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Only in Pocket's panels: an update alert keeps its own Esc.
            let bare = event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
            guard event.keyCode == UInt16(kVK_Escape), bare, store.selection.isActive,
                  event.window is FloatingPanel
            else { return event }
            if groupName != nil {
                groupName = nil
            } else {
                finishSelection()
            }
            return nil
        }
    }

    // MARK: - Bars

    private var actionBar: some View {
        ComposerBar {
            if let name = groupName {
                TextField(L10n.t(.notesGroupName), text: Binding(
                    get: { name },
                    set: { groupName = $0 }
                ))
                .textFieldStyle(.plain)
                .font(Theme.bodyFont)
                .foregroundStyle(Theme.textPrimary)
                .focused($groupNameFocused)
                .onSubmit(confirmGroup)
                .padding(.leading, 8)
                ModuleButton(systemName: "xmark", height: 30) {
                    groupName = nil
                }
                ModuleButton(label: L10n.t(.notesGroup), kind: .light, height: 30, action: confirmGroup)
            } else {
                Text(L10n.f(.notesSelectedCount, selection.count))
                    .font(Theme.subFont)
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.leading, 8)
                Spacer(minLength: 0)
                ModuleButton(
                    label: L10n.t(.notesGroup),
                    systemName: "folder",
                    height: 30,
                    enabled: !selection.isEmpty
                ) {
                    groupName = L10n.t(.notesNewGroup)
                    // The field exists only after this update.
                    Task { @MainActor in groupNameFocused = true }
                }
                ModuleButton(
                    label: L10n.t(.calDelete),
                    systemName: "trash",
                    height: 30,
                    enabled: !selection.isEmpty,
                    tint: Theme.critical.opacity(0.9)
                ) {
                    let batch = selectedNotes
                    withAnimation(.snappy(duration: 0.3)) { store.delete(batch) }
                    finishSelection()
                }
                ModuleButton(label: L10n.t(.notesDone), kind: .light, height: 30, action: finishSelection)
            }
        }
    }

    private func confirmGroup() {
        let batch = selectedNotes
        guard let name = groupName, !batch.isEmpty else { return }
        withAnimation(.snappy(duration: 0.3)) { store.group(batch, named: name) }
        finishSelection()
    }
}

/// Hero card and groups. A view of its own, so that typing in the bars
/// below does not rebuild every row.
private struct NoteGroups: View {
    var store: NotesStore

    private var selection: NoteSelection { store.selection }

    var body: some View {
        if let latest = store.notes.first {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    hero(latest)
                    ForEach(store.sections) { section in
                        sectionView(section)
                    }
                }
            }
        }
    }

    private func sectionView(_ section: NoteSection) -> some View {
        let collapsed = !section.isRoot && store.isCollapsed(section.path)
        return VStack(alignment: .leading, spacing: 8) {
            NoteSectionHeader(
                section: section,
                collapsed: collapsed,
                selecting: selection.isActive,
                checked: selection.allSelected(in: section.notes.map(\.id)),
                onToggleCollapsed: {
                    withAnimation(.snappy(duration: 0.3)) { store.toggleCollapsed(section.path) }
                },
                onToggleAll: {
                    store.selection.toggleAll(in: section.notes.map(\.id))
                }
            )
            if !collapsed {
                GroupedCard {
                    // Past a few screens the rows are built as they scroll
                    // in: thousands at once took seconds and a gigabyte.
                    if section.notes.count > 40 {
                        LazyVStack(spacing: 0) { rows(section.notes) }
                    } else {
                        rows(section.notes)
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private func rows(_ notes: [NoteFile]) -> some View {
        ForEach(notes) { note in
            NoteRow(
                note: note,
                age: age(of: note),
                isLast: note.id == notes.last?.id,
                selecting: selection.isActive,
                checked: selection.contains(note.id)
            ) {
                click(note)
            } onDelete: {
                delete(note)
            }
        }
    }

    private func hero(_ note: NoteFile) -> some View {
        Button {
            click(note)
        } label: {
            HeroCard {
                HStack(spacing: 0) {
                    if selection.isActive {
                        NoteCheckbox(checked: selection.contains(note.id))
                            .padding(.trailing, 8)
                    }
                    Text(L10n.t(.notesContinue))
                        .heroCaption()
                    Text(" · \(age(of: note))")
                        .font(Theme.subFont)
                        .lineLimit(1)
                        .foregroundStyle(Theme.textTertiary)
                    Spacer(minLength: 8)
                    if !selection.isActive {
                        RowRemoveButton { delete(note) }
                            .help(L10n.t(.calDelete))
                    }
                }
                .frame(minHeight: 24)
                Text(note.title)
                    .font(Theme.heroFont)
                    .lineLimit(2)
                    .foregroundStyle(Theme.textPrimary)
                NotePreview(note: note)
            }
        }
        .buttonStyle(PressableStyle())
    }

    private func delete(_ note: NoteFile) {
        withAnimation(.snappy(duration: 0.3)) { store.delete(note) }
    }

    private func age(of note: NoteFile) -> String {
        L10n.age(since: note.modifiedAt, olderThanADay: NotesModuleView.dateFormatter)
    }

    /// Shift extends over the on-screen order, Cmd (or any click while the
    /// mode is on) toggles, a plain click opens.
    private func click(_ note: NoteFile) {
        let flags = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.shift) {
            let order = NoteSections.visibleOrder(store.sections, hero: store.notes.first?.id, isCollapsed: store.isCollapsed)
            store.selection.extend(to: note.id, visibleOrder: order)
        } else if flags.contains(.command) || selection.isActive {
            store.selection.toggle(note.id)
        } else {
            store.open(note)
        }
    }
}

/// Mic, quick capture field, and the folder chooser or Send.
private struct NoteCaptureBar: View {
    @Binding var text: String
    var store: NotesStore
    var speech: SpeechCaptureService

    var body: some View {
        ComposerBar {
            SpeechMicControl(speech: speech, size: 30) { spoken in
                text = text.isEmpty ? spoken : text + " " + spoken
            }
            TextField(L10n.t(.notesQuickPlaceholder), text: $text)
                .textFieldStyle(.plain)
                .font(Theme.bodyFont)
                .foregroundStyle(Theme.textPrimary)
                .onSubmit(submit)
            if text.isEmpty {
                ModuleButton(systemName: "folder", height: 30) {
                    store.pickFolder(activating: true)
                }
                .help(L10n.t(.notesFolder))
            } else {
                // Visible send affordance — Enter works too, but the button
                // removes any guesswork.
                ModuleButton(systemName: "arrow.up", kind: .light, height: 30, action: submit)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .animation(Theme.stateSpring, value: text.isEmpty)
    }

    private func submit() {
        store.quickCapture(text)
        text = ""
    }
}

/// Caption over one block of notes. The root reads "Earlier"; a folder
/// group adds a chevron and collapses on click. In selection mode a
/// leading checkbox picks the whole block.
private struct NoteSectionHeader: View {
    let section: NoteSection
    let collapsed: Bool
    let selecting: Bool
    let checked: Bool
    let onToggleCollapsed: () -> Void
    let onToggleAll: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if selecting {
                Button(action: onToggleAll) {
                    NoteCheckbox(checked: checked)
                }
                .buttonStyle(PressableStyle())
                .padding(.leading, 4)
            }
            if section.isRoot {
                SectionHeader(title: L10n.t(.mailSectionEarlier), trailing: "\(section.notes.count)")
            } else {
                Button(action: onToggleCollapsed) {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.textTertiary)
                            .rotationEffect(.degrees(collapsed ? 0 : 90))
                            .padding(.leading, 4)
                        SectionHeader(title: section.title, trailing: "\(section.notes.count)")
                            .padding(.leading, -4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
            }
        }
    }
}

/// Round pick mark of selection mode.
private struct NoteCheckbox: View {
    let checked: Bool

    var body: some View {
        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(checked ? Theme.accent : Theme.textTertiary)
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
    }
}

/// One note in the grouped list, its age and an always-visible remove
/// button: a hover-only one went undiscovered. In selection mode the ✕
/// gives way to a leading checkbox.
private struct NoteRow: View {
    let note: NoteFile
    let age: String
    let isLast: Bool
    let selecting: Bool
    let checked: Bool
    let onOpen: () -> Void
    let onDelete: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .center, spacing: 12) {
                if selecting {
                    NoteCheckbox(checked: checked)
                        .padding(.trailing, -2)
                }
                Text(note.title)
                    .font(Theme.bodyFont)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Text(age)
                    .font(Theme.subFont)
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(Theme.textTertiary)
                if !selecting {
                    RowRemoveButton(action: onDelete)
                        .help(L10n.t(.calDelete))
                }
            }
            .frame(minHeight: 24)
            .groupedRow(isLast: isLast)
            .background(checked ? Theme.raisedFill.opacity(0.6) : .clear)
        }
        .buttonStyle(PressableStyle())
    }
}

/// The opening lines of a note, read off disk once per note and modification.
private struct NotePreview: View {
    let note: NoteFile

    @State private var text = ""

    var body: some View {
        Text(text)
            .font(Theme.bodyFont)
            .lineSpacing(3)
            .lineLimit(3)
            .truncationMode(.tail)
            .foregroundStyle(Theme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(text.isEmpty ? 0 : 1)
            .task(id: "\(note.id)|\(note.modifiedAt.timeIntervalSince1970)") {
                text = await Self.load(note.url)
            }
    }

    /// Body text without Markdown headings, flattened to one paragraph.
    private static func load(_ url: URL) async -> String {
        await Task.detached(priority: .utility) {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
            defer { try? handle.close() }
            let data = (try? handle.read(upToCount: 2048)) ?? Data()
            let raw = String(decoding: data, as: UTF8.self)
            return raw
                .split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("#") }
                .joined(separator: " ")
        }.value
    }
}
