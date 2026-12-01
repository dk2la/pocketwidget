import AppKit
import Observation
import OSLog
import SwiftUI

/// The Calendar module's state over one or more calendar sources: the
/// system calendars (EventKit) and connected online accounts. It merges
/// their calendars and events, and owns everything the screens show — the
/// visibility choice, the display mode, the displayed month, the detail
/// card and the event form — plus demo mode. It never talks to EventKit or
/// a provider itself, so it runs in unit tests over fake sources.
@MainActor
@Observable
final class CalendarService {
    enum Access: Equatable {
        case unknown
        case granted
        case denied
    }

    /// `.granted` once at least one source has calendars to show: ready, or
    /// an online account that is offline or needs signing in again.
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
    @ObservationIgnored private var loaded: (events: [CalendarEvent], range: DateInterval?) = ([], nil)
    /// Every calendar source, the system one first.
    private(set) var sources: [any CalendarSource]

    /// Calendars the user picked. Empty means "all of them".
    private(set) var enabledCalendarIDs: Set<String> = []
    /// Sources whose calendars join the visibility choice on their first
    /// load (see `addSource(_:showingItsCalendars:)`).
    @ObservationIgnored private var sourcesToShow: Set<String> = []
    /// The switcher's stored account; nil is "All calendars" (see `sourceFilter`).
    private(set) var chosenAccount: String?
    /// Agenda-first: the list is what answers "when is my next meeting";
    /// the grid stays one toggle away.
    private(set) var displayMode: CalendarDisplayMode = .listOnly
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
    /// started (an online account, a month stepped twice) is dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var loadTask: Task<Void, Never>?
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
    ///   - sources: the system source first, then online accounts.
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
        if let stored = defaults.array(forKey: Self.enabledKey) as? [String] {
            enabledCalendarIDs = Set(stored)
        }
        if let raw = defaults.string(forKey: Self.modeKey),
           let mode = CalendarDisplayMode(rawValue: raw) {
            displayMode = mode
        }
        chosenAccount = defaults.string(forKey: Self.accountKey)
        for source in sources { attach(source) }
        updateAccess()
        if access == .granted { reload() }
    }

    // MARK: - Sources

    /// Adds a source (a connected online account) and loads it. A source
    /// with the same id replaces the old one.
    ///
    /// - Parameter showingItsCalendars: a freshly connected account: its
    ///   calendars join a stored visibility choice once they load, so its
    ///   events show straight away. A restored account keeps the choice.
    func addSource(_ source: any CalendarSource, showingItsCalendars: Bool = false) {
        if showingItsCalendars { sourcesToShow.insert(source.id) }
        addSources([source])
    }

    /// Adds several sources with one load: the accounts restored at launch.
    func addSources(_ added: [any CalendarSource]) {
        for source in added {
            sources.first { $0.id == source.id }?.onChange = nil
            sources.removeAll { $0.id == source.id }
            attach(source)
        }
        updateAccess()
        reload()
    }

    /// Drops a source with its calendars, its events and its entries in
    /// the visibility choice.
    func removeSource(id: String) {
        guard let index = sources.firstIndex(where: { $0.id == id }) else { return }
        let source = sources.remove(at: index)
        source.onChange = nil
        sourcesToShow.remove(id)
        let owned = Set(source.calendars.map(\.id))
        let isOwned = { (calendarID: String) in
            owned.contains(calendarID) || CalendarSourceID.providerID(of: calendarID, in: id) != nil
        }
        if isDemo {
            parkedEnabledIDs = parkedEnabledIDs.filter { !isOwned($0) }
        } else if enabledCalendarIDs.contains(where: isOwned) {
            enabledCalendarIDs = enabledCalendarIDs.filter { !isOwned($0) }
            saveVisibility()
        }
        if !isDemo {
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
        sources.first { $0.id == id }?.status
    }

    /// The system calendars wait for the permission (not asked yet, or
    /// refused), so the screens offer "Allow access to Mac calendars".
    /// Never in demo mode.
    var systemCalendarsNeedPermission: Bool {
        // The system source's status is not observable; `access` and the
        // calendars are, and change with it after an answer (the calendars
        // when an online account already made access granted).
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

    /// Granted when any source is ready, or an online account that is
    /// offline or needs signing in again still has events to show (its
    /// picker group offers the way back). Denied only when the system
    /// permission was refused and no account makes up for it. Demo mode
    /// always claims access, and the real answer applies on exit.
    private func updateAccess() {
        guard !isDemo else {
            access = .granted
            return
        }
        access = if sources.contains(where: { $0.status != .needsPermission }) {
            .granted
        } else if permission?.wasRefused == true {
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
        if enabledCalendarIDs.isEmpty {
            enabledCalendarIDs = Set(calendars.map(\.id))
        }
        if enabledCalendarIDs.contains(calendarID) {
            enabledCalendarIDs.remove(calendarID)
        } else {
            enabledCalendarIDs.insert(calendarID)
        }
        if !isDemo {
            saveVisibility()
        }
        reload()
    }

    /// An empty choice already shows everything; a stored one gets the new
    /// account's calendars added, once they are known.
    private func showCalendarsOfNewSources() {
        for source in sources where sourcesToShow.contains(source.id) && !source.calendars.isEmpty {
            sourcesToShow.remove(source.id)
            guard !enabledCalendarIDs.isEmpty else { continue }
            enabledCalendarIDs.formUnion(source.calendars.map(\.id))
            saveVisibility()
        }
    }

    // MARK: - Source switcher

    func setSourceFilter(_ filter: CalendarSourceFilter) {
        switch filter {
        case .all: chosenAccount = nil
        case .account(let key): chosenAccount = key
        }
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
        addCalendarProvider = nil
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
        setSourceFilter(.all)
        closeAddCalendar()
        calendarWasAdded = true
    }

    private func saveVisibility() {
        defaults.set(Array(enabledCalendarIDs), forKey: Self.enabledKey)
    }

    // MARK: - Navigation

    func step(months: Int) {
        guard let next = calendar.date(byAdding: .month, value: months, to: displayedMonth) else { return }
        displayedMonth = next
        reload()
    }

    func select(day: Date) {
        selectedDay = calendar.startOfDay(for: day)
        if !calendar.isDate(selectedDay, equalTo: displayedMonth, toGranularity: .month) {
            displayedMonth = selectedDay
            reload()
        }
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
        if isDemo { return writableCalendars.first?.id }
        let writable = Set(writableCalendars.map(\.id))
        for source in sources {
            if let preferred = source.defaultCalendarID, writable.contains(preferred) {
                return preferred
            }
        }
        return writableCalendars.first?.id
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

    /// Hands the form to the source that owns it — the edited event's
    /// source, or for a new event the source of the picked calendar — and
    /// shows the result's detail card. The month is reloaded so lists and
    /// dots catch up.
    func save(draft: EventDraft) async throws {
        if isDemo {
            saveDemo(draft: draft)
            return
        }
        var draft = draft
        let owner: any CalendarSource
        if let id = draft.id {
            guard let sourceID = sourceIDOfEvent(id), let found = source(id: sourceID) else {
                throw CalendarSourceError.eventNotFound
            }
            owner = found
        } else {
            // A calendar that vanished or turned read-only falls back to the
            // default one, as Calendar.app does.
            if !writableCalendars.contains(where: { $0.id == draft.calendarIdentifier }) {
                guard let fallback = defaultCalendarIdentifier else { throw CalendarSourceError.noWritableCalendar }
                draft.calendarIdentifier = fallback
            }
            guard let info = writableCalendars.first(where: { $0.id == draft.calendarIdentifier }),
                  let found = source(id: info.sourceID)
            else { throw CalendarSourceError.noWritableCalendar }
            owner = found
        }
        let saved = try await owner.save(draft)
        log.info("saved event source=\(owner.id, privacy: .private) new=\(draft.id == nil, privacy: .public)")

        lastError = nil
        isCreating = false
        editingEvent = nil
        selectedEvent = saved
        await refresh()
    }

    /// The source of the event with this `eventIdentifier`: the one open in
    /// the form or the card, else any loaded one.
    private func sourceIDOfEvent(_ eventIdentifier: String) -> String? {
        let known = [editingEvent, selectedEvent].compactMap { $0 }
            + eventsByDay.values.lazy.flatMap { $0 }
        return known.first { $0.eventIdentifier == eventIdentifier }?.sourceID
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

    /// Where the event lives at home: Calendar.app for a system event, the
    /// provider's page for an online one.
    func pageURL(for event: CalendarEvent) -> URL? {
        source(id: event.sourceID)?.pageURL(for: event)
    }

    /// Hands the event to its home app or page. EventKit cannot add
    /// invitees on macOS, so that is where attendees get managed.
    func openInCalendarApp(_ event: CalendarEvent) {
        guard let url = pageURL(for: event) else { return }
        NSWorkspace.shared.open(url)
    }
}

// MARK: - Loading

extension CalendarService {
    /// Starts a load and returns at once; for buttons and change notes.
    func reload() {
        loadTask = Task { await refresh() }
    }

    /// Waits for the load `reload()` started last.
    func settle() async {
        await loadTask?.value
    }

    /// Loads the calendars of every source and the events of the displayed
    /// month (padded by a week on both sides so leading and trailing grid
    /// days show their dots), then shows them unless a newer load started.
    func refresh() async {
        if isDemo {
            reloadDemo()
            return
        }
        generation += 1
        let current = generation
        updateAccess()

        for source in sources where source.status != .needsPermission {
            await source.reloadCalendars()
        }
        guard current == generation, !isDemo else { return }
        showCalendarsOfNewSources()
        let loaded = sources.filter { $0.status != .needsPermission }
        let all = loaded.flatMap(\.calendars)
        noticeAddedCalendars(loaded: Set(loaded.map(\.id)), calendars: all)
        calendars = all.sorted { ($0.sourceTitle, $0.title) < ($1.sourceTitle, $1.title) }
        hasLoadedCalendars = true
        let ready = Set(sources.filter { $0.status == .ready }.map(\.id))
        writableCalendars = all
            .filter { $0.isWritable && ready.contains($0.sourceID) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }

        guard let range = loadedRange() else {
            show([], in: nil)
            return
        }
        var fetched: [CalendarEvent] = []
        var activeCount = 0
        for source in sources where source.status != .needsPermission {
            let active = Set(source.calendars.map(\.id).filter(isEnabled))
            guard !active.isEmpty else { continue }
            activeCount += active.count
            fetched += await source.events(in: range, calendarIDs: active)
        }
        guard current == generation, !isDemo else { return }

        show(fetched, in: range)
        log.info("""
        loaded calendars=\(self.calendars.count, privacy: .public) \
        sources=\(self.sources.count, privacy: .public) \
        active=\(activeCount, privacy: .public) \
        days=\(self.eventsByDay.count, privacy: .public) \
        events=\(fetched.count, privacy: .public)
        """)
    }

    /// The same meeting often exists in several calendars (work Exchange +
    /// a Google invite, or a system calendar and an online account) — keep
    /// the first of each title and exact start and end.
    private static func deduplicated(_ events: [CalendarEvent]) -> [CalendarEvent] {
        var seen = Set<String>()
        return events.filter { event in
            seen.insert("\(event.title)|\(event.start.timeIntervalSince1970)|\(event.end.timeIntervalSince1970)").inserted
        }
    }

    /// The displayed month, padded by a week on both sides, and always the
    /// whole Monday-first week of the selected day — the week-by-hours
    /// grid shows it even when it reaches into the next or previous month.
    private func loadedRange() -> DateInterval? {
        guard let month = calendar.dateInterval(of: .month, for: displayedMonth),
              var start = calendar.date(byAdding: .day, value: -7, to: month.start),
              var end = calendar.date(byAdding: .day, value: 7, to: month.end)
        else { return nil }
        let week = WeekGridLayout.week(containing: selectedDay, calendar: calendar)
        if let first = week.first, let last = week.last,
           let weekEnd = calendar.date(byAdding: .day, value: 1, to: last) {
            start = min(start, first)
            end = max(end, weekEnd)
        }
        return DateInterval(start: start, end: end)
    }

    /// Shows a loaded month. An open detail card follows external edits; a
    /// vanished event keeps its last known values until the user closes it.
    private func show(_ events: [CalendarEvent], in range: DateInterval?) {
        loaded = (events, range)
        showLoaded()
        let grouped = eventsByDay
        if let open = selectedEvent,
           let fresh = grouped.values.lazy.flatMap({ $0 }).first(where: { $0.id == open.id }) {
            selectedEvent = fresh
        }
    }

    /// Groups the last load's events: all of them for `eventsByDay`, the
    /// switcher's account for `shownEventsByDay`. Each list is deduplicated
    /// on its own, so a meeting held in two accounts shows in either.
    private func showLoaded() {
        guard let range = loaded.range else {
            eventsByDay = [:]
            shownEventsByDay = [:]
            return
        }
        eventsByDay = group(Self.deduplicated(loaded.events), in: range)
        switch sourceFilter {
        case .all:
            shownEventsByDay = eventsByDay
        case .account(let key):
            let inAccount = Set(calendars.filter { CalendarSourceAccount.key(of: $0) == key }.map(\.id))
            let events = loaded.events.filter { inAccount.contains($0.calendarIdentifier) }
            shownEventsByDay = group(Self.deduplicated(events), in: range)
        }
    }

    /// Events by the days they cover, each day's list sorted all-day first.
    /// A multi-day event belongs to every day it covers. The last day is
    /// the one containing (end − 1s): an event ending exactly at midnight —
    /// which is how EventKit ends all-day events — must not spill onto the
    /// next day. Clipped to the loaded window so a months-long event does
    /// not register hundreds of days.
    private func group(_ events: [CalendarEvent], in range: DateInterval) -> [Date: [CalendarEvent]] {
        var grouped: [Date: [CalendarEvent]] = [:]
        for event in events {
            var day = max(calendar.startOfDay(for: event.start), range.start)
            let lastDay = min(calendar.startOfDay(for: max(event.start, event.end - 1)), range.end)
            while day <= lastDay {
                grouped[day, default: []].append(event)
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }
        for (day, events) in grouped {
            grouped[day] = events.sorted { lhs, rhs in
                lhs.isAllDay == rhs.isAllDay ? lhs.start < rhs.start : lhs.isAllDay
            }
        }
        return grouped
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
        writableCalendars = demoCalendars
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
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
        show([], in: nil)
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

    /// The scripted events of the displayed month, filtered like the real
    /// ones by the calendar picker.
    private func reloadDemo() {
        guard let range = loadedRange() else {
            show([], in: nil)
            return
        }
        let visible = demoEvents.filter {
            isEnabled($0.calendarIdentifier) && $0.end > range.start && $0.start < range.end
        }
        show(visible, in: range)
    }

    /// Writes the form into the scripted list — a new event or an edit in
    /// place — and shows its detail card, like a real save.
    private func saveDemo(draft: EventDraft) {
        let info = calendars.first { $0.id == draft.calendarIdentifier } ?? writableCalendars.first
        let existing = draft.id.flatMap { id in demoEvents.first { $0.eventIdentifier == id } }
        let id = existing?.id ?? "demo.event.\(UUID().uuidString)"
        let (start, end) = storedRange(of: draft)
        let url = Self.nonEmpty(draft.url).flatMap(URL.init(string:))
        let event = CalendarEvent(
            id: id,
            title: draft.trimmedTitle,
            start: start,
            end: end,
            isAllDay: draft.isAllDay,
            color: info?.color ?? .blue,
            joinURL: url?.scheme?.hasPrefix("http") == true ? url : existing?.joinURL,
            location: Self.nonEmpty(draft.location),
            notes: Self.nonEmpty(draft.notes),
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
        lastError = nil
        isCreating = false
        editingEvent = nil
        selectedEvent = event
        reloadDemo()
    }
}
