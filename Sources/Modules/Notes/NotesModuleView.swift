import AppKit
import SwiftUI

/// "Notes" module: the list (`NotesListView`), the inline editor once a
/// note is open, or the Pocket trash.
struct NotesModuleView: View {
    var store: NotesStore
    var speech: SpeechCaptureService

    var body: some View {
        Group {
            if store.openNote != nil {
                NoteEditorView(store: store, speech: speech)
            } else if store.isShowingTrash {
                NotesTrashView(store: store)
            } else {
                NotesListView(store: store, speech: speech)
            }
        }
        .overlay(alignment: .bottom) {
            // Exactly over the Trash row, above the capture or action bar:
            // the bar's height (ComposerBar's minimum) plus the list spacing.
            NotesUndoToast(store: store)
                .padding(.bottom, Theme.inputHeight + 6 + 10)
        }
        .animation(.snappy(duration: 0.3), value: store.pendingUndo?.serial)
    }

    /// Dates past a day, in the list and the trash.
    static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()
}

/// Inline Markdown editor: editable title (rename on commit), body with
/// debounced autosave, dictation, Delete. The way back to the list is the
/// panel header's chevron.
struct NoteEditorView: View {
    var store: NotesStore
    var speech: SpeechCaptureService

    @FocusState private var bodyFocused: Bool
    @FocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("", text: Bindable(store).editorTitle)
                .textFieldStyle(.plain)
                .font(Theme.titleFont)
                .foregroundStyle(Theme.textPrimary)
                .focused($titleFocused)
                .onSubmit { store.commitTitle() }
            TextEditor(text: Bindable(store).editorText)
                .scrollContentBackground(.hidden)
                .font(Theme.bodyFont)
                .foregroundStyle(Theme.textPrimary)
                .focused($bodyFocused)
                .padding(8)
                .background(Theme.cardFill, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                .onChange(of: store.editorText) { _, _ in
                    store.editorChanged()
                }
            // Save and delete failures and conflict diversions surface here.
            NotesNotice(text: store.lastError)
            SpeechStatusRow(speech: speech)
            HStack {
                SpeechMicControl(speech: speech) { text in
                    appendDictation(text)
                }
                Spacer(minLength: 0)
                // Labelled and in the note itself, like Shelf's: an icon
                // in the panel header went unnoticed.
                // Acts on the note shown now: the click can commit a title
                // rename first, which moves the file to a new path.
                if store.openNote != nil {
                    ModuleButton(
                        label: L10n.t(.calDelete),
                        systemName: "trash",
                        height: Theme.inputHeight,
                        tint: Theme.critical.opacity(0.9)
                    ) {
                        withAnimation(.snappy(duration: 0.3)) { store.deleteOpenNote() }
                    }
                }
            }
        }
        .animation(Theme.stateSpring, value: speech.isRecording)
        .onChange(of: titleFocused) { _, focused in
            if !focused {
                store.commitTitle()
            }
        }
        .onDisappear {
            store.flush()
        }
    }

    private func appendDictation(_ text: String) {
        guard !text.isEmpty else { return }
        if store.editorText.isEmpty {
            store.editorText = text
        } else {
            let separator = store.editorText.hasSuffix("\n") ? "" : "\n"
            store.editorText += separator + text
        }
        store.editorChanged()
    }
}

/// Mic button that flips into a recording chip (blinking dot + elapsed +
/// stop). `onFinish` receives the final transcript.
struct SpeechMicControl: View {
    var speech: SpeechCaptureService
    /// Height of the idle button and the recording chip.
    var size: CGFloat = Theme.inputHeight
    let onFinish: (String) -> Void

    var body: some View {
        if speech.isRecording {
            HStack(spacing: 8) {
                BlinkingDot(color: Theme.critical, size: 6)
                if let startedAt = speech.startedAt {
                    TimelineView(.periodic(from: startedAt, by: 1)) { context in
                        Text(TimeFormat.mmss(context.date.timeIntervalSince(startedAt)))
                            .font(Theme.readoutSFont)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                CircleGlassButton(systemName: "stop.fill", size: size - 10, solid: true) {
                    Task {
                        let text = await speech.stop()
                        if !text.isEmpty {
                            onFinish(text)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .frame(height: size)
            .background(Theme.cardFill, in: Capsule())
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
        } else {
            CircleGlassButton(systemName: "mic", size: size) {
                Task {
                    await speech.start(locale: L10n.shared.language.speechLocale)
                }
            }
        }
    }
}

/// Live transcript line while recording; denied state with a settings link.
struct SpeechStatusRow: View {
    var speech: SpeechCaptureService

    var body: some View {
        if speech.isRecording {
            Text(speech.transcript.isEmpty ? L10n.t(.speechListening) : speech.transcript)
                .font(Theme.subFont)
                .lineLimit(2)
                .truncationMode(.head)
                .foregroundStyle(Theme.accent.opacity(0.85))
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.opacity)
        } else if speech.phase == .denied {
            HStack(spacing: 8) {
                Text(L10n.t(.speechDenied))
                    .font(Theme.subFont)
                    .foregroundStyle(Theme.textTertiary)
                Spacer(minLength: 0)
                GlassCapsuleButton(label: L10n.t(.speechOpenSettings)) {
                    NSWorkspace.shared.openPrivacyPane("Microphone")
                }
            }
            .transition(.opacity)
        }
    }
}
