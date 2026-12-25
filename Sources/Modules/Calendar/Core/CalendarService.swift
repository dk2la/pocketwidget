import AppKit
import Observation
import OSLog
import SwiftUI

/// The Calendar module's state over one or more calendar sources (the
/// system calendars through EventKit in the app). It merges their calendars
/// and events, and owns everything the screens show — the visibility
/// choice, the display mode, the displayed month, the detail card and the
/// event form — plus demo mode. It never talks to EventKit itself, so it
/// runs in unit tests over fake sources.
@MainActor
@Observable
final class CalendarService {
    enum Access: Equatable {
        case unknown
        case granted
        case denied
    }

    /// `.granted` once at least one source has calendars to show: ready, or
    /// unreachable with its last calendars.
    private(set) var access: Access = .unknown
    /// Calendars of every source, sorted by account, then title.
    private(set) var calendars: [CalendarInfo] = []
    /// Events of the displayed month from every enabled calendar, grouped
    /// by day, whatever the source switcher shows. What readers outside the
    /// module (the assistant) see; the module's views read `shownEventsByDay`.
    private(set) var eventsByDay: [Date: [CalendarEvent]] = [:]
    /// Narrowed to the switcher's account: what the module's views show.
    private(set) var shownEventsByDay: [Date: [CalendarEvent]] = [:]
    /// The last load, undeduplicated: a new switcher choice re-filters it.
    @ObservationIgnored private var loaded: (events: [CalendarEvent], range: DateInterval) = ([], DateInterval())
    /// Every calendar source, the system one first.
    private(set) var sources: [any CalendarSource]

    /// Calendars the user picked. Empty means "all of them".
    private(set) var enabledCalendarIDs: Set<String>
    /// The switcher's stored account; nil is "All calendars" (see `sourceFilter`).
    private(set) var chosenAccount: String?
    /// Agenda-first: the list is what answers "when is my next meeting";
    /// the grid stays one toggle away.
    private(set) var displayMode: CalendarDisplayMode
    /// Calendar-visibility picker, shown in place of the content. Lives here
    /// because the panel header owns the toggle.
    var showingPicker = false

    /// "Add calendar" opened on demand (a menu item), over a calendar that
    /// already has calendars. The empty module shows the page anyway
    /// (`showsAddCalendar`).
    private(set) var isAddingCalendar = false
    /// The provider whose steps the page shows; nil shows the tiles.
    private(set) var addCalendarProvider: CalendarProviderGuide.Provider?
    /// A calendar appeared while the page was open: "Done, calendar added"
    /// shows over the calendar until `dismissCalendarAdded()`.
    private(set) var calendarWasAdded = false
    /// The first load finished: an empty calendar list now means "no
    /// calendars", not "not loaded yet".
    private(set) var hasLoadedCalendars = false
    /// What the last load saw: the sources it read and their calendars. A
    /// calendar of one of those sources that was not there is new; the
    /// calendars of a source just let in (the permission given) are not.
    @ObservationIgnored private var lastLoad: (sources: Set<String>, calendars: Set<String>) = ([], [])

    /// Event whose detail card is open — replaces the list.
    private(set) var selectedEvent: CalendarEvent?
    /// Event whose edit form is open; nil while creating or browsing.
    private(set) var editingEvent: CalendarEvent?
    /// The blank form for a new event is open.
    private(set) var isCreating = false
    /// Day the new event is proposed on.
    private(set) var creationDay: Date
    /// The week grid's tapped hour: the new event starts there.
    @ObservationIgnored private var creationStart: Date?
    /// A prefilled form handed over by the assistant; consumed by the next
    /// `newDraft()` so the editor opens with it instead of a blank draft.
    @ObservationIgnored var pendingDraft: EventDraft?
    /// Calendars that accept new and edited events, sorted by title. Only
    /// ready sources offer theirs: a save elsewhere could not succeed.
    private(set) var writableCalendars: [CalendarInfo] = []
    /// Last save/delete failure, shown by the form and the detail card.
    var lastError: String?

    var displayedMonth: Date
    var selectedDay: Date

    /// Demo mode: scripted calendars and events, real sources untouched.
    /// Saves and deletes edit the scripted list so the forms work on camera.
    private(set) var isDemo = false
    @ObservationIgnored private var demoEvents: [CalendarEvent] = []
    @ObservationIgnored private var parkedEnabledIDs: Set<String> = []
    @ObservationIgnored private var parkedAccount: String?

    /// The system calendar permission, asked by `requestAccess()`.
    @ObservationIgnored private let permission: (any CalendarPermission)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    /// Bumped by every load: a slow answer that lands after a newer load
    /// started (a slow source, a month stepped twice) is dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    /// `loadTask` has not started yet.
    @ObservationIgnored private var loadIsPending = false
    @ObservationIgnored private let log = Logger(subsystem: "com.dk2la.pocket", category: "calendar")
    @ObservationIgnored private static let enabledKey = "calendar.enabledIDs"
    @ObservationIgnored private static let modeKey = "calendar.displayMode"
    @ObservationIgnored private static let accountKey = "calendar.sourceAccount"

    /// Monday-first calendar, matching the rest of the UI.
    @ObservationIgnored let calendar: Calendar

    static var mondayFirst: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        return calendar
    }

    /// - Parameters:
    ///   - sources: the system source first, then any others.
    ///   - permission: the system calendar permission (the EventKit source).
    init(
        sources: [any CalendarSource],
        permission: (any CalendarPermission)? = nil,
        defaults: UserDefaults,
        calendar: Calendar = CalendarService.mondayFirst,
        now: @escaping () -> Date = Date.init
    ) {
        self.sources = []
        self.permission = permission
        self.defaults = defaults
        self.calendar = calendar
        self.now = now
        let today = calendar.startOfDay(for: now())
        displayedMonth = now()
        selectedDay = today
        creationDay = today
        enabledCalendarIDs = Set(defaults.stringArray(forKey: Self.enabledKey) ?? [])
        displayMode = defaults.string(forKey: Self.modeKey).flatMap(CalendarDisplayMode.init) ?? .listOnly
        chosenAccount = defaults.string(forKey: Self.accountKey)
        for source in sources { attach(source) }
        updateAccess()
        if access == .granted { reload() }
    }

    // MARK: - Sources

    /// Adds a source and loads it. A source with the same id replaces the
    /// old one.
    func addSource(_ source: any CalendarSource) {
        sources.first { $0.id == source.id }?.onChange = nil
        sources.removeAll { $0.id == source.id }
        attach(source)
        updateAccess()
        reload()
    }

    /// Drops a source with its calendars, its events and its entries in
    /// the visibility choice.
    func removeSource(id: String) {
        guard let index = sources.firstIndex(where: { $0.id == id }) else { return }
        let source = sources.remove(at: index)
        source.onChange = nil
        let owned = Set(source.calendars.map(\.id))
        let isOwned = { (calendarID: String) in
            owned.contains(calendarID) || CalendarSourceID.providerID(of: calendarID, in: id) != nil
        }
        if isDemo {
            parkedEnabledIDs = parkedEnabledIDs.filter { !isOwned($0) }
        } else {
            if enabledCalendarIDs.contains(where: isOwned) {
                enabledCalendarIDs = enabledCalendarIDs.filter { !isOwned($0) }
                saveVisibility()
            }
            calendars.removeAll { $0.sourceID == id }
            writableCalendars.removeAll { $0.sourceID == id }
            loaded.events.removeAll { $0.sourceID == id }
            showLoaded()
            if selectedEvent?.sourceID == id { closeEvent() }
        }
        updateAccess()
        reload()
    }

    func status(ofSource id: String) -> CalendarSourceStatus? {
        source(id: id)?.status
    }

    /// The system calendars wait for the permission (not asked yet, or
    /// refused), so the screens offer "Allow access to calendars". Never in
    /// demo mode.
    var systemCalendarsNeedPermission: Bool {
        // The system source's status is not observable; `access` and the
        // calendars are, and change with it after an answer.
        _ = access
        _ = calendars
        return !isDemo && status(ofSource: CalendarSourceID.eventKit) == .needsPermission
    }

    /// The system permission was refused: only System Settings can turn
    /// it on now (`PermissionGuide`).
    var systemPermissionRefused: Bool {
        permission?.wasRefused == true
    }

    private func attach(_ source: any CalendarSource) {
        source.onChange = { [weak self] in
            guard let self else { return }
            updateAccess()
            reload()
        }
        sources.append(source)
    }

    private func source(id: String) -> (any CalendarSource)? {
        sources.first { $0.id == id }
    }

    /// The sources with calendars to show: ready, or unreachable with
    /// their last ones.
    private var openSources: [any CalendarSource] {
        sources.filter { $0.status != .needsPermission }
    }

    /// Denied only when the system permission was refused and no other
    /// source makes up for it. Demo mode always claims access, and the real
    /// answer applies on exit.
    private func updateAccess() {
        access = if isDemo || !openSources.isEmpty {
            .granted
        } else if systemPermissionRefused {
            .denied
        } else {
            .unknown
        }
    }

    /// Asks for the system calendar permission. The answer may land while
    /// the demo is on; it then applies on exit.
    func requestAccess() async {
        await permission?.requestAccess()
        updateAccess()
        log.info("calendar access: \(String(describing: self.access), privacy: .public)")
        await refresh()
    }

    // MARK: - Settings

    func setDisplayMode(_ mode: CalendarDisplayMode) {
        displayMode = mode
        defaults.set(mode.rawValue, forKey: Self.modeKey)
        // The agenda always starts from now; a month browsed in grid mode
        // would otherwise leave it staring at unloaded days.
        if mode == .listOnly {
            goToToday()
        }
    }

    func isEnabled(_ calendarID: String) -> Bool {
        enabledCalendarIDs.isEmpty || enabledCalendarIDs.contains(calendarID)
    }

    func toggleCalendar(_ calendarID: String) {
        // An empty set means "everything"; materialise it before excluding.
        let enabled = enabledCalendarIDs.isEmpty ? Set(calendars.map(\.id)) : enabledCalendarIDs
        enabledCalendarIDs = enabled.symmetricDifference([calendarID])
        if !isDemo {
            saveVisibility()
        }
        reload()
    }

    // MARK: - Source switcher

    /// Narrows the module's views to one account; nil shows all calendars.
    func setSourceFilter(_ account: String?) {
        chosenAccount = account
        if !isDemo {
            defaults.set(chosenAccount, forKey: Self.accountKey)
        }
        showLoaded()
    }

    // MARK: - Add calendar

    /// The "Add calendar" page shows: opened on demand, a provider's steps
    /// are open (they stay while step one lets the Mac's calendars in), or
    /// the module is empty — no access, or access with no calendars once
    /// loaded.
    var showsAddCalendar: Bool {
        if isAddingCalendar || addCalendarProvider != nil { return true }
        guard !isDemo else { return false }
        return access != .granted || (hasLoadedCalendars && calendars.isEmpty)
    }

    func openAddCalendar() {
        resetScreens()
        calendarWasAdded = false
        isAddingCalendar = true
    }

    /// Opens a provider's steps from the page's tiles.
    func pickProvider(_ provider: CalendarProviderGuide.Provider) {
        addCalendarProvider = provider
    }

    /// Back from a provider's steps to the page's tiles.
    func showAddCalendarTiles() {
        addCalendarProvider = nil
    }

    /// Back to the calendar without adding anything.
    func closeAddCalendar() {
        isAddingCalendar = false
        addCalendarProvider = nil
    }

    func dismissCalendarAdded() {
        calendarWasAdded = false
    }

    /// Compares this load's calendars with the last one while the page
    /// shows: a new one closes the page with "Done, calendar added", joins a
    /// stored visibility choice and turns the switcher to "All calendars",
    /// so its events show straight away whatever account it is in.
    private func noticeAddedCalendars(loaded: Set<String>, calendars all: [CalendarInfo]) {
        let previous = lastLoad
        lastLoad = (loaded, Set(all.map(\.id)))
        guard showsAddCalendar else { return }
        let added = all.filter { previous.sources.contains($0.sourceID) && !previous.calendars.contains($0.id) }
        guard !added.isEmpty else { return }
        log.info("calendar added while the page was open: \(added.count, privacy: .public)")
        if !enabledCalendarIDs.isEmpty {
            enabledCalendarIDs.formUnion(added.map(\.id))
            saveVisibility()
        }
        setSourceFilter(nil)
        closeAddCalendar()
        calendarWasAdded = true
    }

    private func saveVisibility() {
        defaults.set(Array(enabledCalendarIDs), forKey: Self.enabledKey)
    }

    // MARK: - Navigation

    func select(day: Date) {
        selectedDay = calendar.startOfDay(for: day)
        if !calendar.isDate(selectedDay, equalTo: displayedMonth, toGranularity: .month) {
            displayedMonth = selectedDay
            reload()
        }
    }

    /// Moves the selected day by `steps` weeks or days.
    func step(_ steps: Int, columns: WeekGridLayout.Columns) {
        select(day: WeekGridLayout.step(from: selectedDay, by: steps, columns: columns, calendar: calendar))
    }

    func goToToday() {
        displayedMonth = now()
        select(day: now())
        reload()
    }

    /// Every enabled calendar's events on `day`, whatever the switcher
    /// shows: for readers outside the module, such as the assistant.
    func events(forDay day: Date) -> [CalendarEvent] {
        eventsByDay[calendar.startOfDay(for: day)] ?? []
    }

    /// The events the module's views show on `day`: enabled calendars of
    /// the switcher's account.
    func shownEvents(forDay day: Date) -> [CalendarEvent] {
        shownEventsByDay[calendar.startOfDay(for: day)] ?? []
    }

    // MARK: - Detail, create, edit

    func open(_ event: CalendarEvent) {
        lastError = nil
        showingPicker = false
        selectedEvent = event
    }

    func closeEvent() {
        selectedEvent = nil
        editingEvent = nil
        lastError = nil
    }

    func startCreating(on day: Date) {
        guard access == .granted, !writableCalendars.isEmpty else { return }
        lastError = nil
        showingPicker = false
        creationDay = calendar.startOfDay(for: day)
        creationStart = nil
        isCreating = true
    }

    /// The new-event form for an empty slot of the week grid: on that day,
    /// starting at `start`, one hour long.
    func startCreating(at start: Date) {
        startCreating(on: start)
        guard isCreating else { return }
        creationStart = start
    }

    func cancelCreating() {
        isCreating = false
        lastError = nil
    }

    func startEditing(_ event: CalendarEvent) {
        guard event.isEditable else { return }
        lastError = nil
        editingEvent = event
    }

    func cancelEditing() {
        editingEvent = nil
        lastError = nil
    }

    /// Calendar new events land in unless the user picks another one: the
    /// first source's own preference (the system default calendar), else
    /// the first writable calendar.
    var defaultCalendarIdentifier: String? {
        let writable = writableCalendars.map(\.id)
        let preferred = isDemo ? [] : sources.compactMap(\.defaultCalendarID)
        return preferred.first(where: writable.contains) ?? writable.first
    }

    /// Blank form for `creationDay` (at the grid's slot, when one was
    /// picked) on the default calendar — or the draft
    /// the assistant prepared, once.
    func newDraft() -> EventDraft {
        if let pending = pendingDraft {
            pendingDraft = nil
            return pending
        }
        let calendarID = defaultCalendarIdentifier ?? ""
        if let start = creationStart {
            return EventDraft(calendarIdentifier: calendarID, start: start, end: start.addingTimeInterval(3600))
        }
        return EventDraft.new(on: creationDay, calendarIdentifier: calendarID, calendar: calendar)
    }

    /// Hands the form to the source that owns it and shows the result's
    /// detail card. The month is reloaded so lists and dots catch up.
    func save(draft: EventDraft) async throws {
        let saved = isDemo ? saveDemo(draft) : try await saveToSource(draft)
        lastError = nil
        isCreating = false
        editingEvent = nil
        selectedEvent = saved
        await refresh()
    }

    /// The owner is the edited event's source, or for a new event the
    /// source of the picked calendar.
    private func saveToSource(_ draft: EventDraft) async throws -> CalendarEvent {
        var draft = draft
        let owner: any CalendarSource
        if let id = draft.id {
            guard let found = sourceIDOfEvent(id).flatMap(source) else { throw CalendarSourceError.eventNotFound }
            owner = found
        } else {
            // A calendar that vanished or turned read-only falls back to the
            // default one, as Calendar.app does.
            let picked = writableCalendars.first { $0.id == draft.calendarIdentifier }
                ?? writableCalendars.first { $0.id == defaultCalendarIdentifier }
            guard let picked, let found = source(id: picked.sourceID) else { throw CalendarSourceError.noWritableCalendar }
            draft.calendarIdentifier = picked.id
            owner = found
        }
        let saved = try await owner.save(draft)
        log.info("saved event source=\(owner.id, privacy: .private) new=\(draft.id == nil, privacy: .public)")
        return saved
    }

    /// The source of the event with this `eventIdentifier`: the one open in
    /// the form or the card, else any loaded one.
    private func sourceIDOfEvent(_ eventIdentifier: String) -> String? {
        let open = [editingEvent, selectedEvent].compactMap { $0 }
        return (open + eventsByDay.values.joined()).first { $0.eventIdentifier == eventIdentifier }?.sourceID
    }

    /// Removes this occurrence only; the detail card closes with it.
    func delete(_ event: CalendarEvent) async throws {
        if isDemo {
            demoEvents.removeAll { $0.id == event.id }
        } else {
            guard let owner = source(id: event.sourceID) else { throw CalendarSourceError.eventNotFound }
            try await owner.delete(event)
            log.info("deleted event source=\(owner.id, privacy: .private)")
        }
        lastError = nil
        if selectedEvent?.id == event.id { closeEvent() }
        await refresh()
    }

    /// Hands the event to its home app or page (Calendar.app for a system
    /// event). EventKit cannot add invitees on macOS, so that is where
    /// attendees get managed.
    func openInCalendarApp(_ event: CalendarEvent) {
        guard let url = source(id: event.sourceID)?.pageURL(for: event) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Runs a save or a delete; a failure shows on the form or the card.
    func attempt(_ change: () async throws -> Void) async {
        do {
            try await change()
        } catch {
            lastError = error.calendarMessage
        }
    }
}

// MARK: - Loading

extension CalendarService {
    /// Starts a load and returns at once; for buttons and change notes.
    /// Calls made before it starts share it.
    func reload() {
        guard !loadIsPending else { return }
        loadIsPending = true
        loadTask = Task {
            loadIsPending = false
            await refresh()
        }
    }

    /// Waits for the load `reload()` started last.
    func settle() async {
        await loadTask?.value
    }

    /// Loads the calendars of every source and the events of the displayed
    /// month, then shows them unless a newer load started.
    func refresh() async {
        let range = loadedRange()
        guard !isDemo else {
            show(demoEvents.filter {
                isEnabled($0.calendarIdentifier) && $0.end > range.start && $0.start < range.end
            }, in: range)
            return
        }
        generation += 1
        let current = generation
        updateAccess()

        for source in openSources {
            await source.reloadCalendars()
        }
        guard current == generation else { return }
        let open = openSources
        let all = open.flatMap(\.calendars)
        noticeAddedCalendars(loaded: Set(open.map(\.id)), calendars: all)
        calendars = all.sorted { ($0.sourceTitle, $0.title) < ($1.sourceTitle, $1.title) }
        hasLoadedCalendars = true
        writableCalendars = Self.writable(open.filter { $0.status == .ready }.flatMap(\.calendars))

        var fetched: [CalendarEvent] = []
        var activeCount = 0
        for source in openSources {
            let active = Set(source.calendars.map(\.id).filter(isEnabled))
            guard !active.isEmpty else { continue }
            activeCount += active.count
            fetched += await source.events(in: range, calendarIDs: active)
        }
        guard current == generation else { return }

        show(fetched, in: range)
        log.info("""
        loaded calendars=\(self.calendars.count, privacy: .public) \
        sources=\(self.sources.count, privacy: .public) \
        active=\(activeCount, privacy: .public) \
        days=\(self.eventsByDay.count, privacy: .public) \
        events=\(fetched.count, privacy: .public)
        """)
    }

    private static func writable(_ calendars: [CalendarInfo]) -> [CalendarInfo] {
        calendars
            .filter(\.isWritable)
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// The displayed month, padded by a week on both sides so leading and
    /// trailing days show their dots, and always the whole Monday-first
    /// week of the selected day — the week-by-hours grid shows it even when
    /// it reaches into the next or previous month.
    private func loadedRange() -> DateInterval {
        let week = WeekGridLayout.week(containing: selectedDay, calendar: calendar)
        guard let month = calendar.dateInterval(of: .month, for: displayedMonth),
              let start = calendar.date(byAdding: .day, value: -7, to: month.start),
              let end = calendar.date(byAdding: .day, value: 7, to: month.end),
              let monday = week.first, let sunday = week.last,
              let weekEnd = calendar.date(byAdding: .day, value: 1, to: sunday)
        else { return DateInterval(start: selectedDay, duration: 0) }
        return DateInterval(start: min(start, monday), end: max(end, weekEnd))
    }

    /// Shows a loaded month. An open detail card follows external edits; a
    /// vanished event keeps its last known values until the user closes it.
    private func show(_ events: [CalendarEvent], in range: DateInterval) {
        loaded = (events, range)
        showLoaded()
        if let open = selectedEvent,
           let fresh = eventsByDay.values.joined().first(where: { $0.id == open.id }) {
            selectedEvent = fresh
        }
    }

    /// Groups the last load's events: all of them for `eventsByDay`, the
    /// switcher's account for `shownEventsByDay`. Each list is deduplicated
    /// on its own, so a meeting held in two accounts shows in either.
    private func showLoaded() {
        eventsByDay = grouped(loaded.events)
        guard let account = sourceFilter else {
            shownEventsByDay = eventsByDay
            return
        }
        let inAccount = Set(calendars(in: account).map(\.id))
        shownEventsByDay = grouped(loaded.events.filter { inAccount.contains($0.calendarIdentifier) })
    }

    /// Events by the days they cover, each day's list sorted all-day first.
    /// The same meeting often exists in several calendars (work Exchange + a
    /// Google invite): the first of each title and exact start and end is
    /// kept. A multi-day event belongs to every day it covers, clipped to the
    /// loaded window so a months-long one does not register hundreds of days.
    private func grouped(_ events: [CalendarEvent]) -> [Date: [CalendarEvent]] {
        var seen = Set<String>()
        var days: [Date: [CalendarEvent]] = [:]
        for event in events {
            let times = "\(event.start.timeIntervalSince1970)|\(event.end.timeIntervalSince1970)"
            guard seen.insert("\(event.title)|\(times)").inserted else { continue }
            var day = max(calendar.startOfDay(for: event.start), loaded.range.start)
            let lastDay = min(event.lastDay(in: calendar), loaded.range.end)
            while day <= lastDay {
                days[day, default: []].append(event)
                guard day < lastDay, let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }
        return days.mapValues { events in
            events.sorted { $0.isAllDay == $1.isAllDay ? $0.start < $1.start : $0.isAllDay }
        }
    }
}

// MARK: - Demo mode

extension CalendarService {
    /// Shows scripted calendars as a fully granted account. The real
    /// calendar choice is parked; the real sources are left alone.
    func enterDemo(calendars demoCalendars: [CalendarInfo], events: [CalendarEvent]) {
        guard !isDemo else { return }
        isDemo = true
        // A real load still in flight must not land on the demo.
        generation += 1
        parkedEnabledIDs = enabledCalendarIDs
        enabledCalendarIDs = []
        parkedAccount = chosenAccount
        chosenAccount = nil
        demoEvents = events
        access = .granted
        calendars = demoCalendars
        writableCalendars = Self.writable(demoCalendars)
        resetScreens()
        goToToday()
    }

    func exitDemo() {
        guard isDemo else { return }
        isDemo = false
        demoEvents = []
        enabledCalendarIDs = parkedEnabledIDs
        chosenAccount = parkedAccount
        resetScreens()
        updateAccess()
        calendars = []
        writableCalendars = []
        show([], in: DateInterval())
        goToToday()
    }

    private func resetScreens() {
        selectedEvent = nil
        editingEvent = nil
        isCreating = false
        showingPicker = false
        isAddingCalendar = false
        addCalendarProvider = nil
        lastError = nil
    }

    /// Writes the form into the scripted list: a new event or an edit in
    /// place.
    private func saveDemo(_ draft: EventDraft) -> CalendarEvent {
        let info = calendars.first { $0.id == draft.calendarIdentifier } ?? writableCalendars.first
        let existing = draft.id.flatMap { id in demoEvents.first { $0.eventIdentifier == id } }
        let id = existing?.id ?? "demo.event.\(UUID().uuidString)"
        let (start, end) = draft.storedRange(in: calendar)
        let url = draft.url.nonBlank.flatMap { URL(string: $0) }
        let event = CalendarEvent(
            id: id,
            title: draft.trimmedTitle,
            start: start,
            end: end,
            isAllDay: draft.isAllDay,
            color: info?.color ?? .blue,
            joinURL: url?.scheme?.hasPrefix("http") == true ? url : existing?.joinURL,
            location: draft.location.nonBlank,
            notes: draft.notes.nonBlank,
            url: url,
            calendarTitle: info?.title ?? "",
            calendarIdentifier: info?.id ?? "",
            attendees: existing?.attendees ?? [],
            isEditable: true,
            eventIdentifier: id,
            sourceID: CalendarSourceID.demo
        )
        demoEvents.removeAll { $0.id == id }
        demoEvents.append(event)
        return event
    }
}
