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

/// One trashed note: title, when it was deleted and from which folder,
/// Restore and Delete forever.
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
        let deleted = L10n.f(.notesDeletedAgo, L10n.age(since: item.trashedAt, olderThanADay: NotesModuleView.dateFormatter))
        let folder = (item.originPath as NSString).deletingLastPathComponent
        return folder.isEmpty ? deleted : "\(deleted) · \(folder.replacingOccurrences(of: "/", with: " / "))"
    }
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
