import SwiftUI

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
