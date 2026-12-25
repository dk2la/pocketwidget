import SwiftUI

/// The one header every module panel gets: `[back?] TITLE …… [actions] [✕]`.
/// Modules draw no chrome of their own — their navigation state lives in the
/// services and this view reads it, so every tab speaks the same grammar:
/// chevron to go up, module title, the module's few actions on the right.
struct PanelHeaderView: View {
    let tab: ModuleTab
    var services: ModuleServices
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            ModuleBackButton(tab: tab, services: services)
            Text(tab.title)
                .font(Theme.titleFont)
                .lineLimit(1)
                .foregroundStyle(Theme.textPrimary)
                .padding(.leading, 4)
            if tab == .email, let badge = services.emailService.unreadBadge {
                Text(badge)
                    .font(Theme.captionFont)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 18, minHeight: 18)
                    .background(Theme.critical, in: Capsule())
                    .padding(.leading, 4)
            }
            if tab == .calendar, services.calendarService.displayMode == .listOnly, services.calendarService.isOnEventsScreen {
                // The agenda's date; the week view carries its own range.
                Text(CalendarService.dayFormatter.string(from: Date()))
                    .font(Theme.bodyFont)
                    .lineLimit(1)
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.leading, 6)
            }
            Spacer(minLength: 0)
            ModuleAccessoriesView(tab: tab, services: services)
            HeaderIconButton("xmark", action: onClose)
        }
        .padding(.horizontal, Theme.panelInset - 4)
        .padding(.top, 10)
        .padding(.bottom, 2)
    }
}

/// Chevron shown whenever the module is one level deep; always returns to
/// the module's root.
private struct ModuleBackButton: View {
    let tab: ModuleTab
    var services: ModuleServices

    var body: some View {
        if let back = backAction {
            HeaderIconButton("chevron.left", action: back)
        }
    }

    private var backAction: (() -> Void)? {
        switch tab {
        case .email:
            let mail = services.emailService
            if mail.isComposeOpen { return mail.closeCompose }
            if mail.openMessage != nil { return mail.closeMessage }
            if mail.needsSetup, mail.setup.isActive { return mail.setup.cancel }
        case .notes:
            let notes = services.notesStore
            if notes.openNote != nil {
                return {
                    notes.commitTitle()
                    notes.closeEditor()
                }
            }
            if notes.isShowingTrash { return notes.closeTrash }
        case .calendar:
            // Form → card → list, one level per chevron.
            let calendar = services.calendarService
            if calendar.addCalendarProvider != nil { return calendar.showAddCalendarTiles }
            if calendar.isAddingCalendar { return calendar.closeAddCalendar }
            if calendar.editingEvent != nil { return calendar.cancelEditing }
            if calendar.isCreating { return calendar.cancelCreating }
            if calendar.selectedEvent != nil { return calendar.closeEvent }
            if calendar.showingPicker { return { calendar.showingPicker = false } }
        case .assistant:
            // Form → chooser → chat. The chooser has no way back while
            // there is no provider to chat with.
            let setup = services.assistantService.setup
            if services.assistantService.isDemo || setup.phase == .closed { return nil }
            if setup.phase != .chooser || setup.canClose { return setup.back }
        case .chats:
            return ChatsHeader.backAction(for: services.chatsService)
        default:
            break
        }
        return nil
    }
}

/// The module's few header actions on the widget panel.
private struct ModuleAccessoriesView: View {
    let tab: ModuleTab
    var services: ModuleServices

    var body: some View {
        switch tab {
        case .email:
            emailAccessories
        case .calendar:
            calendarAccessories
        case .assistant:
            assistantAccessories
        case .notes:
            notesAccessories
        case .clipboard:
            clearButton(isShown: !services.clipboardStore.entries.isEmpty, action: services.clipboardStore.clear)
        case .shelf:
            clearButton(isShown: !services.shelfStore.items.isEmpty, action: services.shelfStore.clear)
        case .playbooks:
            HeaderIconButton("plus", help: L10n.t(.playAdd)) {
                requestSettings()
            }
        case .chats:
            ChatsHeaderAccessories(service: services.chatsService)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func clearButton(isShown: Bool, action: @escaping () -> Void) -> some View {
        if isShown {
            HeaderIconButton("trash", help: L10n.t(.clipClear), action: action)
        }
    }

    /// "Select" / "Done" toggles the list's selection mode; "+" hides
    /// while it is on, since a click there should pick, not create.
    @ViewBuilder
    private var notesAccessories: some View {
        let store = services.notesStore
        // An open note carries its own Delete, in the editor.
        if store.openNote == nil, !store.isShowingTrash {
            if !store.notes.isEmpty || store.selection.isActive {
                let selecting = store.selection.isActive
                // Worded: an icon alone would hide the rare mode switch.
                HeaderButton {
                    withAnimation(Theme.stateSpring) {
                        if selecting {
                            store.selection.clear()
                        } else {
                            store.selection.begin()
                        }
                    }
                } label: { hovered in
                    HeaderButtonText(text: L10n.t(selecting ? .notesDone : .notesSelect))
                        .foregroundStyle(selecting ? Theme.accent : hovered ? Theme.textPrimary : Theme.textSecondary)
                }
            }
            if !store.selection.isActive {
                HeaderIconButton("plus", help: L10n.t(.notesNew)) {
                    store.create()
                }
            }
        }
    }

    @ViewBuilder
    private var emailAccessories: some View {
        let service = services.emailService
        if !service.needsSetup, !service.isComposeOpen {
            if let message = service.openMessage {
                // Sent and Spam mail is not in the inbox — nothing to archive.
                if service.canArchive(message) {
                    HeaderIconButton("archivebox", help: L10n.t(.mailArchive)) {
                        service.archive(message)
                    }
                }
                HeaderIconButton("arrow.up.forward.app", help: L10n.t(.mailOpenInApp)) {
                    service.openInMailApp()
                }
            } else {
                HeaderIconButton("square.and.pencil", help: L10n.t(.mailNewMessage)) {
                    service.startNewMail()
                }
                HeaderIconButton(
                    "magnifyingglass",
                    help: L10n.t(.mailSearch),
                    active: service.isSearchOpen
                ) {
                    service.toggleSearch()
                }
                HeaderIconButton("arrow.clockwise", help: L10n.t(.mailRefresh)) {
                    service.refresh()
                }
            }
        }
    }

    @ViewBuilder
    private var calendarAccessories: some View {
        let service = services.calendarService
        // The detail card and the form carry their own actions; the header
        // only adds to the list.
        if service.access == .granted, service.isOnEventsScreen {
            CalendarSourceMenu(service: service)
            if !service.writableCalendars.isEmpty {
                HeaderIconButton("plus", help: L10n.t(.calNewEvent)) {
                    service.startCreating(on: service.selectedDay)
                }
            }
            ForEach(CalendarDisplayMode.allCases) { mode in
                HeaderIconButton(mode.icon, active: service.displayMode == mode) {
                    service.setDisplayMode(mode)
                }
            }
        }
    }

    @ViewBuilder
    private var assistantAccessories: some View {
        let assistant = services.assistantService
        if let config = assistant.config, assistant.isDemo || !assistant.setup.isOpen {
            // Who answers; opens the chooser over the conversation. It has
            // to be read, not guessed from a glyph.
            HeaderButton(help: L10n.t(.asstChangeProvider)) {
                services.speechSynthesis.stop()
                if !assistant.isDemo {
                    assistant.setup.open()
                }
            } label: { hovered in
                HeaderButtonText(text: providerLabel(config), systemName: "chevron.down")
                    .foregroundStyle(hovered ? Theme.textSecondary : Theme.textTertiary)
            }
            HeaderIconButton("waveform", active: assistant.isVoiceMode) {
                let enabled = !assistant.isVoiceMode
                assistant.setVoiceMode(enabled)
                if !enabled {
                    services.speechSynthesis.stop()
                }
            }
            if !assistant.transcript.isEmpty {
                HeaderIconButton("trash") {
                    services.speechSynthesis.stop()
                    assistant.clearTranscript()
                }
            }
        }
    }

    /// "Claude", "ChatGPT", or the service behind an own key.
    private func providerLabel(_ config: AssistantConfig) -> String {
        guard !config.provider.isCLI else { return config.provider.title }
        return AssistantAPIPreset.matching(config.baseURL)?.title ?? L10n.t(.asstOwnKey)
    }
}

/// What every header action is: a 28pt high target with a tile behind it while
/// the pointer is over it. `label` draws the content for that state.
private struct HeaderButton<Label: View>: View {
    var help = ""
    let action: () -> Void
    @ViewBuilder let label: (_ hovered: Bool) -> Label

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            label(hovered).headerTile(hovered)
        }
        .buttonStyle(PressableStyle())
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.15), value: hovered)
        .help(help)
    }
}

extension View {
    /// The 28pt high target of a header action, lit while hovered.
    func headerTile(_ hovered: Bool) -> some View {
        frame(height: 28)
            .background(hovered ? Theme.raisedFill : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
    }
}

/// The words of a header action that has them, with an optional glyph.
private struct HeaderButtonText: View {
    let text: String
    var systemName: String?

    var body: some View {
        HStack(spacing: 4) {
            Text(text)
                .font(Theme.subFont)
                .fontWeight(.medium)
                .lineLimit(1)
            if let systemName {
                Image(systemName: systemName)
                    .font(.system(size: 8, weight: .semibold))
            }
        }
        .padding(.horizontal, 8)
    }
}

struct HeaderIconButton: View {
    let systemName: String
    var help: String
    var active: Bool
    let action: () -> Void

    init(
        _ systemName: String,
        help: String = "",
        active: Bool = false,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.help = help
        self.active = active
        self.action = action
    }

    var body: some View {
        HeaderButton(help: help, action: action) { hovered in
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? Theme.accent : hovered ? Theme.textSecondary : Theme.textTertiary)
                .frame(width: 28)
        }
    }
}
