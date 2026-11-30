import XCTest

/// One connected account seen through the calendar service: its calendars
/// and events next to the system ones, writes going to its provider, and
/// how it degrades when the provider cannot be reached or refuses access.
@MainActor
final class OnlineCalendarSourceTests: XCTestCase {
    private var defaults: UserDefaults!
    private var client: FakeOnlineCalendarClient!
    private var system: FakeCalendarSource!
    private var clock = Date(timeIntervalSince1970: 1_773_144_000)

    private let account = CalendarAccount(id: "acc1", provider: .google, address: "anna@example.com")

    /// Fixed so day boundaries never depend on the machine running the tests.
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }()

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "OnlineCalendarSourceTests-\(UUID().uuidString)")
        client = FakeOnlineCalendarClient(calendars: [
            .fake("primary", title: "Anna", color: "#3366CC", primary: true),
            .fake("holidays", title: "Holidays", color: nil, writable: false),
        ])
        system = FakeCalendarSource(
            id: CalendarSourceID.eventKit,
            status: .needsPermission,
            calendars: [.fake("home", title: "Home", source: CalendarSourceID.eventKit)]
        )
    }

    private func qualified(_ id: String) -> String { CalendarSourceID.qualified(id, in: account.id) }

    /// `hour` o'clock on `day` March 2026, UTC.
    private func march(_ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
    }

    private func makeSource() -> OnlineCalendarSource {
        OnlineCalendarSource(account: account, client: client, calendar: calendar, now: { [unowned self] in clock })
    }

    private func makeService(_ source: OnlineCalendarSource, system: FakeCalendarSource? = nil) async -> CalendarService {
        let system = system ?? self.system!
        let service = CalendarService(
            sources: [system, source],
            permission: system,
            defaults: defaults,
            calendar: calendar,
            now: { [unowned self] in clock }
        )
        await service.settle()
        await service.refresh()
        return service
    }

    private func titles(on day: Int, in service: CalendarService) -> [String] {
        service.events(forDay: march(day)).map(\.title)
    }

    // MARK: Calendars

    func testAnOnlineAccountAloneGrantsAccessWithoutTheSystemPermission() async {
        system.refused = true
        let service = await makeService(makeSource())

        XCTAssertEqual(service.access, .granted)
        XCTAssertEqual(system.accessRequests, 0)
    }

    func testTheAccountsCalendarsAreListedUnderItsAddressAndQualified() async {
        let service = await makeService(makeSource())

        XCTAssertEqual(service.calendars.map(\.id), [qualified("primary"), qualified("holidays")])
        XCTAssertEqual(Set(service.calendars.map(\.sourceTitle)), ["anna@example.com"])
        XCTAssertEqual(Set(service.calendars.map(\.sourceID)), [account.id])
        XCTAssertEqual(service.writableCalendars.map(\.id), [qualified("primary")])
        XCTAssertEqual(service.defaultCalendarIdentifier, qualified("primary"))
    }

    // MARK: Events

    func testEventsAreMappedWithTheirCalendarAndEditability() async throws {
        let page = URL(string: "https://calendar.google.com/event?eid=abc")!
        client.remoteEvents = [
            .fake(id: "e1", calendar: "primary", title: "Standup", start: march(10, 9), end: march(10, 10), pageURL: page),
            .fake(id: "e2", calendar: "primary", title: "Their review", start: march(10, 11), end: march(10, 12), isOwn: false),
            .fake(id: "e3", calendar: "holidays", title: "  ", start: march(10), end: march(11), isAllDay: true),
        ]
        let service = await makeService(makeSource())

        let events = service.events(forDay: march(10))
        XCTAssertEqual(events.map(\.title), ["(No title)", "Standup", "Their review"])
        let standup = try XCTUnwrap(events.first { $0.title == "Standup" })
        XCTAssertTrue(standup.isEditable)
        XCTAssertEqual(standup.sourceID, account.id)
        XCTAssertEqual(standup.calendarIdentifier, qualified("primary"))
        XCTAssertEqual(standup.calendarTitle, "Anna")
        XCTAssertEqual(standup.pageURL, page)
        XCTAssertEqual(service.pageURL(for: standup), page)
        XCTAssertTrue(standup.eventIdentifier.hasPrefix(account.id + "|"))
        XCTAssertFalse(try XCTUnwrap(events.first { $0.title == "Their review" }).isEditable, "someone else's invite")
        XCTAssertFalse(try XCTUnwrap(events.first { $0.isAllDay }).isEditable, "read-only calendar")
        // The all-day event ends at midnight and stays on its one day.
        XCTAssertEqual(titles(on: 11, in: service), [])
    }

    func testOnlyEnabledCalendarsAreAskedForEvents() async {
        let service = await makeService(makeSource())
        service.toggleCalendar(qualified("holidays"))
        await service.settle()
        client.resetRequests()

        await service.refresh()

        XCTAssertEqual(client.requests(.events).map(\.calendarID), ["primary"])
    }

    func testTheSameMeetingInASystemCalendarIsShownOnce() async {
        system.status = .ready
        system.storedEvents = [
            .fake(id: "sys1", title: "Planning", start: march(10, 14), end: march(10, 15), calendar: "home", source: system.id),
        ]
        client.remoteEvents = [.fake(id: "e1", calendar: "primary", title: "Planning", start: march(10, 14), end: march(10, 15))]
        let service = await makeService(makeSource())

        XCTAssertEqual(titles(on: 10, in: service), ["Planning"])
    }

    // MARK: Offline and lost access

    func testAnUnreachableProviderKeepsTheLastEventsAndRecovers() async {
        client.remoteEvents = [.fake(id: "e1", calendar: "primary", title: "Standup", start: march(10, 9), end: march(10, 10))]
        let source = makeSource()
        let service = await makeService(source)

        client.failure = .unreachable
        await service.refresh()
        await service.settle()

        XCTAssertEqual(service.status(ofSource: account.id), .unreachable)
        XCTAssertEqual(titles(on: 10, in: service), ["Standup"])
        XCTAssertEqual(service.calendars.count, 2, "the calendars stay listed")

        client.failure = nil
        clock += 3600
        await service.refresh()
        await service.settle()

        XCTAssertEqual(service.status(ofSource: account.id), .ready)
        XCTAssertEqual(titles(on: 10, in: service), ["Standup"])
    }

    func testRevokedAccessNeedsSignInAgainKeepsEventsAndStopsAsking() async {
        client.remoteEvents = [.fake(id: "e1", calendar: "primary", title: "Standup", start: march(10, 9), end: march(10, 10))]
        let source = makeSource()
        let service = await makeService(source)

        client.failure = .accessRevoked
        clock += 3600
        await service.refresh()
        await service.settle()

        XCTAssertEqual(service.status(ofSource: account.id), .needsSignInAgain)
        XCTAssertEqual(titles(on: 10, in: service), ["Standup"])
        XCTAssertTrue(service.writableCalendars.isEmpty)

        client.resetRequests()
        client.failure = nil
        clock += 3600
        await service.refresh()

        XCTAssertTrue(client.requests.isEmpty, "no request can succeed without a new sign-in")
        XCTAssertEqual(service.status(ofSource: account.id), .needsSignInAgain)
    }

    func testAnUnreachableProviderNeverTurnsIntoSignInAgainNorClearsIt() async {
        let source = makeSource()
        let service = await makeService(source)
        client.failure = .unreachable
        await service.refresh()
        XCTAssertEqual(source.status, .unreachable)

        client.failure = .accessRevoked
        clock += 3600
        await service.refresh()
        XCTAssertEqual(source.status, .needsSignInAgain)

        client.failure = .unreachable
        clock += 3600
        await service.refresh()
        XCTAssertEqual(source.status, .needsSignInAgain)
    }

    func testSigningInAgainBringsTheAccountBack() async {
        client.remoteEvents = [.fake(id: "e1", calendar: "primary", title: "Standup", start: march(10, 9), end: march(10, 10))]
        let source = makeSource()
        let service = await makeService(source)
        client.failure = .accessRevoked
        clock += 3600
        await service.refresh()
        await service.settle()

        client.failure = nil
        source.signedInAgain()
        await service.settle()

        XCTAssertEqual(service.status(ofSource: account.id), .ready)
        XCTAssertEqual(titles(on: 10, in: service), ["Standup"])
        XCTAssertEqual(service.writableCalendars.map(\.id), [qualified("primary")])
    }

    // MARK: Calendar list

    func testTheCalendarListIsFetchedAgainOnlyEveryFewMinutes() async {
        let service = await makeService(makeSource())
        client.resetRequests()

        service.step(months: 1)
        await service.settle()
        service.step(months: -1)
        await service.settle()
        XCTAssertTrue(client.requests(.calendars).isEmpty)
        XCTAssertFalse(client.requests(.events).isEmpty)

        clock += 6 * 60
        await service.refresh()
        XCTAssertEqual(client.requests(.calendars).count, 1)
    }

    // MARK: Writing

    func testANewEventIsCreatedInThePickedOnlineCalendar() async throws {
        let service = await makeService(makeSource())
        let draft = EventDraft(title: " Review ", calendarIdentifier: qualified("primary"), start: march(12, 10), end: march(12, 11))

        try await service.save(draft: draft)

        let created = try XCTUnwrap(client.requests(.create).first)
        XCTAssertEqual(created.calendarID, "primary")
        XCTAssertEqual(created.draft?.title, "Review")
        XCTAssertEqual(created.draft?.start, march(12, 10))
        XCTAssertEqual(created.draft?.end, march(12, 11))
        XCTAssertEqual(created.draft?.isAllDay, false)
        XCTAssertEqual(service.selectedEvent?.sourceID, account.id)
        XCTAssertEqual(titles(on: 12, in: service), ["Review"])
    }

    func testAnAllDayDraftGoesOutAsItsFirstAndLastDay() async throws {
        let service = await makeService(makeSource())
        // What the form holds for 12–13 March: the last day, any time.
        var draft = EventDraft(title: "Trip", calendarIdentifier: qualified("primary"), start: march(12, 10), end: march(13, 10))
        draft.isAllDay = true

        try await service.save(draft: draft)

        let sent = try XCTUnwrap(client.requests(.create).first?.draft)
        XCTAssertTrue(sent.isAllDay)
        XCTAssertEqual(sent.start, march(12))
        XCTAssertEqual(sent.end, march(13))
        XCTAssertEqual(sent.timeZone, calendar.timeZone.identifier)
    }

    func testAnEditGoesToTheEventsOwnCalendarAndOccurrence() async throws {
        client.remoteEvents = [.fake(id: "e1", calendar: "primary", title: "Standup", start: march(10, 9), end: march(10, 10))]
        let service = await makeService(makeSource())
        let standup = try XCTUnwrap(service.events(forDay: march(10)).first)
        var draft = EventDraft(event: standup, calendar: calendar)
        draft.title = "Standup (moved)"
        draft.start = march(10, 10)
        draft.end = march(10, 11)

        try await service.save(draft: draft)

        let update = try XCTUnwrap(client.requests(.update).first)
        XCTAssertEqual(update.eventID, "e1")
        XCTAssertEqual(update.calendarID, "primary")
        XCTAssertEqual(update.draft?.title, "Standup (moved)")
        XCTAssertEqual(update.draft?.start, march(10, 10))
        XCTAssertEqual(titles(on: 10, in: service), ["Standup (moved)"])
    }

    func testDeletingSendsTheOccurrenceToTheProvider() async throws {
        client.remoteEvents = [.fake(id: "e1", calendar: "primary", title: "Standup", start: march(10, 9), end: march(10, 10))]
        let service = await makeService(makeSource())
        let standup = try XCTUnwrap(service.events(forDay: march(10)).first)

        try await service.delete(standup)

        XCTAssertEqual(client.requests(.delete), [.init(kind: .delete, calendarID: "primary", eventID: "e1")])
        XCTAssertEqual(titles(on: 10, in: service), [])
    }

    func testTheProvidersRefusalReachesTheForm() async {
        let service = await makeService(makeSource())
        client.failure = .rejected("The calendar is full.")
        let draft = EventDraft(title: "Review", calendarIdentifier: qualified("primary"), start: march(12, 10), end: march(12, 11))

        do {
            try await service.save(draft: draft)
            XCTFail("the save went through")
        } catch {
            XCTAssertEqual(error as? CalendarSourceError, .rejected("The calendar is full."))
            XCTAssertEqual(error.localizedDescription, "The calendar is full.")
        }
        XCTAssertTrue(service.isCreating || service.selectedEvent == nil)
    }

    func testAnEventGoneAtTheProviderIsReportedAsGone() async throws {
        client.remoteEvents = [.fake(id: "e1", calendar: "primary", title: "Standup", start: march(10, 9), end: march(10, 10))]
        let service = await makeService(makeSource())
        let standup = try XCTUnwrap(service.events(forDay: march(10)).first)
        client.failure = .notFound

        do {
            try await service.delete(standup)
            XCTFail("the delete went through")
        } catch {
            XCTAssertEqual(error as? CalendarSourceError, .eventNotFound)
        }
    }

    func testAnAccountThatNeedsSignInAgainRefusesWritesWithoutAsking() async throws {
        client.remoteEvents = [.fake(id: "e1", calendar: "primary", title: "Standup", start: march(10, 9), end: march(10, 10))]
        let source = makeSource()
        let service = await makeService(source)
        let standup = try XCTUnwrap(service.events(forDay: march(10)).first)
        client.failure = .accessRevoked
        clock += 3600
        await service.refresh()
        client.resetRequests()

        do {
            try await source.delete(standup)
            XCTFail("the delete went through")
        } catch {
            XCTAssertEqual(error as? CalendarSourceError, .unavailable(.needsSignInAgain))
        }
        XCTAssertTrue(client.requests.isEmpty)
    }

    func testAWriteThatFindsAccessGoneAsksForSignInAgain() async throws {
        let source = makeSource()
        let service = await makeService(source)
        client.failure = .accessRevoked
        let draft = EventDraft(title: "Review", calendarIdentifier: qualified("primary"), start: march(12, 10), end: march(12, 11))

        do {
            try await service.save(draft: draft)
            XCTFail("the save went through")
        } catch {
            XCTAssertEqual(error as? CalendarSourceError, .unavailable(.needsSignInAgain))
        }
        XCTAssertEqual(source.status, .needsSignInAgain)
    }
}
