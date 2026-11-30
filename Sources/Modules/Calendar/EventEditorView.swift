import SwiftUI

/// Create/edit form on an opaque sheet filling the module: title, calendar,
/// all-day, start/end, location, URL, notes, then Cancel / Save. Invitees
/// cannot be set through EventKit on macOS — the caption under the fields
/// sends the user to Calendar.app for that.
struct EventEditorView: View {
    var service: CalendarService
    var accounts: CalendarAccounts
    /// nil while creating; the event being rewritten otherwise.
    var editing: CalendarEvent?

    @State private var draft: EventDraft
    /// A save is on its way to the source; a second tap would create the
    /// event twice.
    @State private var saving = false
    @FocusState private var titleFocused: Bool

    init(service: CalendarService, accounts: CalendarAccounts, editing: CalendarEvent?) {
        self.service = service
        self.accounts = accounts
        self.editing = editing
        let initial = editing.map { EventDraft(event: $0, calendar: service.calendar) } ?? service.newDraft()
        _draft = State(initialValue: initial)
    }

    private var isNew: Bool { editing == nil }

    /// An online event stays in its calendar: the source ignores another
    /// calendar on edit, so the form does not offer one.
    private var calendarLocked: Bool {
        guard let editing else { return false }
        return accounts.account(id: editing.sourceID) != nil
    }

    /// The event lives in an online account, where invitees are managed on
    /// the provider's site, not in Calendar.
    private var isOnline: Bool {
        if let editing { return accounts.account(id: editing.sourceID) != nil }
        let sourceID = service.writableCalendars.first { $0.id == draft.calendarIdentifier }?.sourceID
        return sourceID.map { accounts.account(id: $0) != nil } ?? false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.t(isNew ? .calNewEvent : .calEditEvent))
                .font(Theme.headlineFont)
                .foregroundStyle(Theme.textPrimary)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    fields
                    if !isOnline {
                        inviteesHint
                    }
                }
                .padding(.trailing, 4)
            }
            if let error = service.lastError {
                Text(error)
                    .font(Theme.subFont)
                    .lineLimit(2)
                    .foregroundStyle(Theme.critical)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                GlassCapsuleButton(label: L10n.t(.mailCancel)) {
                    cancel()
                }
                GlassCapsuleButton(label: L10n.t(.calSave), isPrimary: true, enabled: draft.isValid && !saving) {
                    save()
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Opaque on purpose: nothing may show through under text being
        // typed — same rule as the mail reply sheet.
        .background(Theme.sheetFill, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .onAppear { titleFocused = true }
        .onChange(of: draft.isAllDay) { _, allDay in
            if allDay {
                draft.start = service.calendar.startOfDay(for: draft.start)
                draft.end = service.calendar.startOfDay(for: max(draft.start, draft.end))
            } else if draft.end <= draft.start {
                draft.end = draft.start.addingTimeInterval(3600)
            }
        }
        .onChange(of: draft.start) { old, new in
            // Moving the start drags the end along, keeping the duration
            // (whole days for an all-day event).
            let calendar = service.calendar
            if draft.isAllDay {
                let days = calendar.dateComponents(
                    [.day],
                    from: calendar.startOfDay(for: old),
                    to: calendar.startOfDay(for: draft.end)
                ).day ?? 0
                draft.end = calendar.date(byAdding: .day, value: max(0, days), to: new) ?? new
            } else {
                let duration = max(0, draft.end.timeIntervalSince(old))
                draft.end = new.addingTimeInterval(duration)
            }
        }
    }

    // MARK: - Fields

    private var fields: some View {
        VStack(spacing: 0) {
            fieldRow(L10n.t(.calTitleField)) {
                TextField("", text: $draft.title)
                    .textFieldStyle(.plain)
                    .font(Theme.bodyFont)
                    .foregroundStyle(Theme.textPrimary)
                    .focused($titleFocused)
            }
            Hairline()
            fieldRow(L10n.t(.modCalendar)) {
                calendarPicker
                Spacer(minLength: 0)
            }
            Hairline()
            fieldRow(L10n.t(.calAllDay)) {
                InstrumentToggle(isOn: $draft.isAllDay)
                Spacer(minLength: 0)
            }
            Hairline()
            fieldRow(L10n.t(.calStarts)) {
                datePicker($draft.start)
                Spacer(minLength: 0)
            }
            Hairline()
            fieldRow(L10n.t(.calEnds)) {
                datePicker($draft.end)
                Spacer(minLength: 0)
            }
            Hairline()
            fieldRow(L10n.t(.calLocationField)) {
                TextField("", text: $draft.location)
                    .textFieldStyle(.plain)
                    .font(Theme.bodyFont)
                    .foregroundStyle(Theme.textPrimary)
            }
            Hairline()
            fieldRow(L10n.t(.calURLField)) {
                TextField("", text: $draft.url)
                    .textFieldStyle(.plain)
                    .font(Theme.bodyFont)
                    .foregroundStyle(Theme.textPrimary)
            }
            Hairline()
            fieldRow(L10n.t(.calNotesField), alignment: .top) {
                TextEditor(text: $draft.notes)
                    .scrollContentBackground(.hidden)
                    .font(Theme.bodyFont)
                    .foregroundStyle(Theme.textPrimary)
                    .frame(minHeight: 54)
                    .padding(.leading, -5)
            }
        }
        .background(Theme.cardFill, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    private func fieldRow<Content: View>(
        _ label: String,
        alignment: VerticalAlignment = .center,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: alignment, spacing: 8) {
            Text(label)
                .font(Theme.captionFont)
                .foregroundStyle(Theme.textQuaternary)
                .frame(width: 62, alignment: .leading)
                .padding(.top, alignment == .top ? 3 : 0)
            content()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    @ViewBuilder
    private var calendarPicker: some View {
        let current = service.writableCalendars.first { $0.id == draft.calendarIdentifier }
        if calendarLocked {
            calendarLabel(
                title: current?.title ?? editing?.calendarTitle,
                color: current?.color ?? editing?.color,
                isMenu: false
            )
        } else {
            Menu {
                let groups = CalendarGroups.make(
                    service.writableCalendars,
                    accounts: accounts.accounts,
                    keepingEmptyAccounts: false
                )
                // One flat list while only system calendars can take the
                // event, as before online accounts; a section per account
                // otherwise.
                if groups.count == 1, groups[0].account == nil {
                    calendarItems(groups[0].calendars)
                } else {
                    ForEach(groups) { group in
                        Section(group.title) {
                            calendarItems(group.calendars)
                        }
                    }
                }
            } label: {
                calendarLabel(title: current?.title, color: current?.color, isMenu: true)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private func calendarItems(_ calendars: [CalendarInfo]) -> some View {
        ForEach(calendars) { calendar in
            Button {
                draft.calendarIdentifier = calendar.id
            } label: {
                if calendar.id == draft.calendarIdentifier {
                    Label(calendar.title, systemImage: "checkmark")
                } else {
                    Text(calendar.title)
                }
            }
        }
    }

    /// The picked calendar: a menu while it can change, plain text for an
    /// online event, which stays where it is.
    private func calendarLabel(title: String?, color: Color?, isMenu: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color ?? Theme.textQuaternary)
                .frame(width: 8, height: 8)
            Text(title ?? "—")
                .font(Theme.subFont)
                .lineLimit(1)
            if isMenu {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
            }
        }
        .foregroundStyle(isMenu ? Theme.textPrimary : Theme.textSecondary)
        .padding(.horizontal, isMenu ? 10 : 0)
        .padding(.vertical, 4)
        .background(isMenu ? Theme.raisedFill : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .fixedSize()
    }

    private func datePicker(_ date: Binding<Date>) -> some View {
        DatePicker(
            "",
            selection: date,
            displayedComponents: draft.isAllDay ? [.date] : [.date, .hourAndMinute]
        )
        .datePickerStyle(.field)
        .labelsHidden()
        // AppKit-backed control: pin it to the dark appearance so it does
        // not draw black text on the dark sheet under a light system theme.
        .environment(\.colorScheme, .dark)
        .fixedSize()
    }

    /// EventKit cannot add attendees on macOS; Calendar.app can. For an
    /// existing event the link saves the form first, then hands over.
    private var inviteesHint: some View {
        HStack(spacing: 6) {
            Text(L10n.t(.calInviteesHint))
                .font(Theme.captionFont)
                .foregroundStyle(Theme.textQuaternary)
            if let editing {
                Button {
                    save()
                    // `save` replaces the selection with the fresh snapshot;
                    // fall back to the original if it failed.
                    service.openInCalendarApp(service.selectedEvent ?? editing)
                } label: {
                    Text(L10n.t(.calOpenInCalendar))
                        .font(Theme.captionFont)
                        .foregroundStyle(Theme.accent)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }

    // MARK: - Actions

    private func save() {
        guard !saving else { return }
        saving = true
        let draft = draft
        Task {
            defer { saving = false }
            do {
                try await service.save(draft: draft)
            } catch {
                service.lastError = error.localizedDescription
            }
        }
    }

    private func cancel() {
        if isNew {
            service.cancelCreating()
        } else {
            service.cancelEditing()
        }
    }
}
