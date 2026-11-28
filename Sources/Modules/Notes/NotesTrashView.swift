import SwiftUI

/// The Pocket trash as a second screen of the Notes module, like the
/// editor: each trashed note with Restore and Delete forever, Empty trash
/// at the bottom. The way back to the list is the panel header's chevron.
struct NotesTrashView: View {
    var store: NotesStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            items.emptyScreen(when: store.trashedNotes.isEmpty) {
                ModuleEmptyScreen(label: L10n.t(.notesTrashEmpty), sublabel: nil)
            }
            NotesNotice(text: store.lastError)
            if !store.trashedNotes.isEmpty {
                HStack {
                    ModuleButton(label: L10n.t(.notesShowInFinder), systemName: "folder", height: Theme.inputHeight) {
                        store.revealTrash()
                    }
                    Spacer(minLength: 0)
                    ModuleButton(
                        label: L10n.t(.notesEmptyTrash),
                        systemName: "trash",
                        height: Theme.inputHeight,
                        tint: Theme.critical.opacity(0.9)
                    ) {
                        withAnimation(.snappy(duration: 0.3)) { store.emptyTrash() }
                    }
                }
            }
        }
    }

    private var items: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: L10n.t(.notesTrash), trailing: "\(store.trashedNotes.count)")
                GroupedCard {
                    ForEach(Array(store.trashedNotes.enumerated()), id: \.element.id) { index, item in
                        TrashedNoteRow(
                            item: item,
                            isLast: index == store.trashedNotes.count - 1,
                            onRestore: { withAnimation(.snappy(duration: 0.3)) { store.restore(item) } },
                            onDelete: { withAnimation(.snappy(duration: 0.3)) { store.deleteForever(item) } }
                        )
                    }
                }
            }
        }
    }
}

private struct TrashedNoteRow: View {
    let item: TrashedNote
    let isLast: Bool
    let onRestore: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(Theme.bodyFont)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(Theme.textPrimary)
                Text(subtitle)
                    .font(Theme.captionFont)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 0)
            GlassCapsuleButton(label: L10n.t(.notesRestore), action: onRestore)
            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.critical.opacity(0.9))
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.raisedFill))
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(PressableStyle())
            .help(L10n.t(.notesDeleteForever))
        }
        .groupedRow(isLast: isLast)
    }

    /// "deleted 5 min · Work" — the folder only when it is not the root.
    private var subtitle: String {
        let deleted = L10n.f(.notesDeletedAgo, L10n.age(since: item.trashedAt, olderThanADay: Self.dateFormatter))
        let folder = (item.originPath as NSString).deletingLastPathComponent
        return folder.isEmpty ? deleted : "\(deleted) · \(folder.replacingOccurrences(of: "/", with: " / "))"
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()
}

/// "Trash (N)" at the bottom of the notes list; hidden while it is empty.
struct NotesTrashRow: View {
    var store: NotesStore

    var body: some View {
        if !store.trashedNotes.isEmpty {
            Button {
                store.showTrash()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                    Text("\(L10n.t(.notesTrash)) (\(store.trashedNotes.count))")
                        .font(Theme.subFont)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.textQuaternary)
                }
                .cardRow()
            }
            .buttonStyle(PressableStyle())
        }
    }
}

/// "Moved to trash · Undo" after a delete, for about four seconds. A new
/// step replaces it; the store keeps the step it can undo.
struct NotesUndoToast: View {
    var store: NotesStore

    static let lifetime: Duration = .seconds(4)

    var body: some View {
        if let step = store.pendingUndo {
            HStack(spacing: 10) {
                Text(message(for: step))
                    .font(Theme.subFont)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button {
                    withAnimation(.snappy(duration: 0.3)) { store.undo() }
                } label: {
                    Text(L10n.t(.notesUndo))
                        .font(Theme.subFont)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(PressableStyle())
            }
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(Theme.sheetFill, in: Capsule())
            .overlay(Capsule().stroke(Theme.hairline, lineWidth: 1))
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: step.serial) {
                try? await Task.sleep(for: Self.lifetime)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) { store.dismissUndo(step) }
            }
        }
    }

    private func message(for step: NotesUndo) -> String {
        switch step.kind {
        case .trashed:
            step.count == 1 ? L10n.t(.notesMovedToTrash) : L10n.f(.notesMovedCountToTrash, step.count)
        case .grouped:
            L10n.f(.notesMovedCountToGroup, step.count)
        }
    }
}

/// A failed action or a conflict diversion, under the list or the editor.
struct NotesNotice: View {
    let text: String?

    var body: some View {
        if let text {
            Text(text)
                .font(Theme.captionFont)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.opacity)
        }
    }
}
