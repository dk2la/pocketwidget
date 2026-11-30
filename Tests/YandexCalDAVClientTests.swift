import XCTest

/// The Yandex calendar client, driven through its public interface against
/// a fake CalDAV server behind the shared HTTP port.
final class YandexCalDAVClientTests: XCTestCase {
    private let moscow = TimeZone(identifier: "Europe/Moscow")!
    private let utc = TimeZone(identifier: "UTC")!
    private let collection = "/calendars/me%40yandex.ru/events-default/"

    // MARK: - Discovery

    func testDiscoversCalendarsWithColourWritabilityAndPrimary() async throws {
        let server = FakeCalDAVServer()
        await server.discovery(home: """
        <d:response><d:href>/calendars/me%40yandex.ru/</d:href>
          <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop>
          <d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
        <d:response><d:href>/calendars/me%40yandex.ru/events-5/</d:href>
          <d:propstat><d:prop>
            <d:displayname>Work</d:displayname>
            <x:calendar-color>#00AAFFFF</x:calendar-color>
            <d:resourcetype><d:collection/><c:calendar/></d:resourcetype>
            <c:supported-calendar-component-set><c:comp name="VEVENT"/></c:supported-calendar-component-set>
            <d:current-user-privilege-set><d:privilege><d:read/></d:privilege></d:current-user-privilege-set>
          </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
        <d:response><d:href>/calendars/me%40yandex.ru/events-default/</d:href>
          <d:propstat><d:prop>
            <d:displayname>Мои события</d:displayname>
            <x:calendar-color>#ff0000</x:calendar-color>
            <d:resourcetype><d:collection/><c:calendar/></d:resourcetype>
            <d:current-user-privilege-set><d:privilege><d:read/></d:privilege><d:privilege><d:write/></d:privilege></d:current-user-privilege-set>
          </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
        <d:response><d:href>/calendars/me%40yandex.ru/todos-1/</d:href>
          <d:propstat><d:prop>
            <d:displayname>Tasks</d:displayname>
            <d:resourcetype><d:collection/><c:calendar/></d:resourcetype>
            <c:supported-calendar-component-set><c:comp name="VTODO"/></c:supported-calendar-component-set>
          </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
        """)

        let calendars = try await client(server).calendars()

        XCTAssertEqual(calendars, [
            RemoteCalendar(id: "/calendars/me%40yandex.ru/events-5/", title: "Work", colorHex: "#00AAFF", isWritable: false, isPrimary: false),
            RemoteCalendar(id: collection, title: "Мои события", colorHex: "#FF0000", isWritable: true, isPrimary: true),
        ])
        let requests = await server.requests
        XCTAssertEqual(requests.map(\.httpMethod), ["PROPFIND", "PROPFIND", "PROPFIND"])
        XCTAssertEqual(requests.map { $0.value(forHTTPHeaderField: "Depth") }, ["0", "0", "1"])
        XCTAssertEqual(requests.last?.url?.path, "/calendars/me@yandex.ru")
        XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "Authorization"), "OAuth key-1")
    }

    func testCalendarWithoutPrivilegesIsWritable() async throws {
        let server = FakeCalDAVServer()
        await server.discovery(home: """
        <d:response><d:href>/calendars/me%40yandex.ru/events-7/</d:href>
          <d:propstat><d:prop><d:displayname>Home</d:displayname>
            <d:resourcetype><d:collection/><c:calendar/></d:resourcetype></d:prop>
          <d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
        """)

        let calendars = try await client(server).calendars()

        XCTAssertEqual(calendars, [
            RemoteCalendar(id: "/calendars/me%40yandex.ru/events-7/", title: "Home", colorHex: nil, isWritable: true, isPrimary: true),
        ])
    }

    // MARK: - Events

    func testMapsTimedEventWithAttendeesAndOrganizer() async throws {
        let server = FakeCalDAVServer()
        await server.report(events: [("/e/one.ics", """
        BEGIN:VCALENDAR
        BEGIN:VEVENT
        UID:one
        DTSTART;TZID=Europe/Moscow:20261201T100000
        DTEND;TZID=Europe/Moscow:20261201T113000
        SUMMARY:Design review\\, round 2
        LOCATION:Room 4
        DESCRIPTION:Agenda\\nJoin: https://telemost.yandex.ru/j/123
        ORGANIZER;CN=Boss:mailto:boss@yandex.ru
        ATTENDEE;CN=Boss;PARTSTAT=ACCEPTED:mailto:boss@yandex.ru
        ATTENDEE;CN=Me;PARTSTAT=TENTATIVE:mailto:ME@yandex.ru
        ATTENDEE;PARTSTAT=NEEDS-ACTION:mailto:guest@example.com
        END:VEVENT
        END:VCALENDAR
        """)])

        let events = try await client(server).events(calendarID: collection, in: december)

        let event = try XCTUnwrap(events.first)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(event.id, "/e/one.ics")
        XCTAssertEqual(event.calendarID, collection)
        XCTAssertEqual(event.title, "Design review, round 2")
        XCTAssertEqual(event.start, date(2026, 12, 1, 7, 0, in: utc))
        XCTAssertEqual(event.end, date(2026, 12, 1, 8, 30, in: utc))
        XCTAssertFalse(event.isAllDay)
        XCTAssertEqual(event.location, "Room 4")
        XCTAssertEqual(event.notes, "Agenda\nJoin: https://telemost.yandex.ru/j/123")
        XCTAssertEqual(event.joinURL, URL(string: "https://telemost.yandex.ru/j/123"))
        XCTAssertFalse(event.isOwn)
        XCTAssertNil(event.pageURL)
        XCTAssertEqual(event.attendees, [
            CalendarEvent.Attendee(name: "Boss", email: "boss@yandex.ru", status: .accepted, isOrganizer: true, isCurrentUser: false),
            CalendarEvent.Attendee(name: "Me", email: "ME@yandex.ru", status: .tentative, isOrganizer: false, isCurrentUser: true),
            CalendarEvent.Attendee(name: "", email: "guest@example.com", status: .pending, isOrganizer: false, isCurrentUser: false),
        ])

        let report = try await server.firstRequest()
        XCTAssertEqual(report.httpMethod, "REPORT")
        XCTAssertEqual(report.value(forHTTPHeaderField: "Depth"), "1")
        let body = String(decoding: report.httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(body.contains("<C:expand start=\"20261201T000000Z\" end=\"20270101T000000Z\"/>"), body)
        XCTAssertTrue(body.contains("<C:time-range start=\"20261201T000000Z\" end=\"20270101T000000Z\"/>"), body)
    }

    func testMapsUTCAllDayAndOwnEventsAndDropsOnesOutsideTheRange() async throws {
        let server = FakeCalDAVServer()
        await server.report(events: [
            ("/e/utc.ics", """
            BEGIN:VCALENDAR
            BEGIN:VEVENT
            UID:utc
            DTSTART:20261203T090000Z
            DURATION:PT45M
            SUMMARY:Standup
            URL:https://meet.example.com/abc
            ORGANIZER:mailto:Me@Yandex.ru
            END:VEVENT
            END:VCALENDAR
            """),
            ("/e/day.ics", """
            BEGIN:VCALENDAR
            BEGIN:VEVENT
            UID:day
            DTSTART;VALUE=DATE:20261205
            DTEND;VALUE=DATE:20261207
            SUMMARY:Trip
            END:VEVENT
            END:VCALENDAR
            """),
            ("/e/old.ics", """
            BEGIN:VCALENDAR
            BEGIN:VEVENT
            UID:old
            DTSTART:20250101T090000Z
            DTEND:20250101T100000Z
            SUMMARY:Long ago
            END:VEVENT
            END:VCALENDAR
            """),
        ])

        let events = try await client(server).events(calendarID: collection, in: december)

        XCTAssertEqual(events.map(\.title), ["Standup", "Trip"])
        let standup = events[0]
        XCTAssertEqual(standup.end, date(2026, 12, 3, 9, 45, in: utc))
        XCTAssertEqual(standup.url, URL(string: "https://meet.example.com/abc"))
        XCTAssertEqual(standup.joinURL, URL(string: "https://meet.example.com/abc"))
        XCTAssertTrue(standup.isOwn)
        let trip = events[1]
        XCTAssertTrue(trip.isAllDay)
        XCTAssertEqual(trip.start, date(2026, 12, 5, 0, 0, in: moscow))
        XCTAssertEqual(trip.end, date(2026, 12, 7, 0, 0, in: moscow))
        XCTAssertTrue(trip.isOwn)
    }

    func testExpandedOccurrencesCarryTheirRecurrenceID() async throws {
        let server = FakeCalDAVServer()
        await server.report(events: [("/e/weekly.ics", """
        BEGIN:VCALENDAR
        BEGIN:VEVENT
        UID:weekly
        RECURRENCE-ID:20261207T070000Z
        DTSTART:20261207T070000Z
        DTEND:20261207T080000Z
        SUMMARY:Weekly
        END:VEVENT
        BEGIN:VEVENT
        UID:weekly
        RECURRENCE-ID:20261214T070000Z
        DTSTART:20261214T090000Z
        DTEND:20261214T100000Z
        SUMMARY:Weekly (moved)
        END:VEVENT
        END:VCALENDAR
        """)])

        let events = try await client(server).events(calendarID: collection, in: december)

        XCTAssertEqual(events.map(\.title), ["Weekly", "Weekly (moved)"])
        XCTAssertEqual(events.map(\.start), [date(2026, 12, 7, 7, 0, in: utc), date(2026, 12, 14, 9, 0, in: utc)])
        XCTAssertNotEqual(events[0].id, events[1].id)
        XCTAssertTrue(events.allSatisfy { $0.id.hasPrefix("/e/weekly.ics") })
    }

    // MARK: - Create

    func testCreatePutsANewResource() async throws {
        let server = FakeCalDAVServer()
        await server.answer(status: 201)
        var draft = RemoteEventDraft(
            title: "Lunch, maybe",
            start: date(2026, 12, 2, 9, 0, in: utc),
            end: date(2026, 12, 2, 10, 0, in: utc),
            isAllDay: false,
            location: "Cafe",
            notes: "Bring\nbadge",
            url: URL(string: "https://example.com/x")
        )
        draft.timeZone = "Europe/Moscow"

        let event = try await client(server).create(draft, calendarID: collection)

        let put = try await server.firstRequest()
        XCTAssertEqual(put.httpMethod, "PUT")
        XCTAssertEqual(put.value(forHTTPHeaderField: "If-None-Match"), "*")
        XCTAssertEqual(put.value(forHTTPHeaderField: "Content-Type"), "text/calendar; charset=utf-8")
        let path = try XCTUnwrap(put.url?.path)
        XCTAssertTrue(path.hasPrefix("/calendars/me@yandex.ru/events-default/"), path)
        XCTAssertTrue(path.hasSuffix(".ics"), path)
        let uid = String((path as NSString).lastPathComponent.dropLast(4))
        let vevent = try XCTUnwrap(component(put))
        XCTAssertEqual(vevent.first("UID")?.value, uid)
        XCTAssertNotNil(vevent.first("DTSTAMP"))
        XCTAssertEqual(vevent.first("DTSTART")?.value, "20261202T090000Z")
        XCTAssertEqual(vevent.first("DTEND")?.value, "20261202T100000Z")
        XCTAssertEqual(vevent.first("SUMMARY")?.text, "Lunch, maybe")
        XCTAssertEqual(vevent.first("LOCATION")?.text, "Cafe")
        XCTAssertEqual(vevent.first("DESCRIPTION")?.text, "Bring\nbadge")
        XCTAssertEqual(vevent.first("URL")?.value, "https://example.com/x")
        XCTAssertTrue(body(put).contains("PRODID:"))
        XCTAssertEqual(event.title, "Lunch, maybe")
        XCTAssertEqual(event.id, collection + uid + ".ics")
        XCTAssertTrue(event.isOwn)
    }

    func testCreateAllDayWritesDatesWithExclusiveEnd() async throws {
        let server = FakeCalDAVServer()
        await server.answer(status: 201)
        var draft = RemoteEventDraft(
            title: "Holiday",
            start: date(2026, 12, 30, 0, 0, in: moscow),
            end: date(2026, 12, 31, 0, 0, in: moscow),
            isAllDay: true
        )
        draft.timeZone = "Europe/Moscow"

        let event = try await client(server).create(draft, calendarID: collection)

        let first = try await server.firstRequest()
        let vevent = try XCTUnwrap(component(first))
        XCTAssertEqual(vevent.first("DTSTART")?.parameters["VALUE"], "DATE")
        XCTAssertEqual(vevent.first("DTSTART")?.value, "20261230")
        XCTAssertEqual(vevent.first("DTEND")?.value, "20270101")
        XCTAssertTrue(event.isAllDay)
        XCTAssertEqual(event.end, date(2027, 1, 1, 0, 0, in: moscow))
    }

    // MARK: - Update

    func testUpdateReplacesFieldsOfASingleEventWithIfMatch() async throws {
        let server = FakeCalDAVServer()
        await server.answer(status: 200, body: """
        BEGIN:VCALENDAR
        PRODID:-//Yandex//EN
        BEGIN:VEVENT
        UID:one
        DTSTART:20261201T070000Z
        DURATION:PT1H
        SUMMARY:Old
        LOCATION:Old room
        ATTENDEE;PARTSTAT=ACCEPTED:mailto:guest@example.com
        END:VEVENT
        END:VCALENDAR
        """, etag: "\"v1\"")
        await server.answer(status: 204)
        let draft = RemoteEventDraft(
            title: "New",
            start: date(2026, 12, 1, 8, 0, in: utc),
            end: date(2026, 12, 1, 9, 30, in: utc),
            isAllDay: false
        )

        let event = try await client(server).update(eventID: "/e/one.ics", calendarID: collection, with: draft)

        let requests = await server.requests
        XCTAssertEqual(requests.map(\.httpMethod), ["GET", "PUT"])
        XCTAssertEqual(requests[1].value(forHTTPHeaderField: "If-Match"), "\"v1\"")
        let vevent = try XCTUnwrap(component(requests[1]))
        XCTAssertEqual(vevent.first("UID")?.value, "one")
        XCTAssertEqual(vevent.first("SUMMARY")?.text, "New")
        XCTAssertEqual(vevent.first("DTSTART")?.value, "20261201T080000Z")
        XCTAssertEqual(vevent.first("DTEND")?.value, "20261201T093000Z")
        XCTAssertNil(vevent.first("DURATION"))
        XCTAssertNil(vevent.first("LOCATION"))
        XCTAssertNotNil(vevent.first("ATTENDEE"))
        XCTAssertEqual(event.id, "/e/one.ics")
        XCTAssertEqual(event.title, "New")
    }

    func testUpdateOccurrenceAddsAnOverrideInTheSeriesZone() async throws {
        let server = FakeCalDAVServer()
        await server.answer(status: 200, body: recurringResource, etag: "\"v2\"")
        await server.answer(status: 204)
        let draft = RemoteEventDraft(
            title: "Weekly (moved)",
            start: date(2026, 12, 14, 9, 0, in: utc),
            end: date(2026, 12, 14, 10, 0, in: utc),
            isAllDay: false
        )
        let occurrence = try await occurrenceID(on: date(2026, 12, 14, 7, 0, in: utc))

        let event = try await client(server).update(eventID: occurrence, calendarID: collection, with: draft)

        let put = await server.requests[1]
        XCTAssertEqual(put.value(forHTTPHeaderField: "If-Match"), "\"v2\"")
        let events = try XCTUnwrap(ICalendar.parse(body(put)).first).components.filter { $0.name == "VEVENT" }
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0].first("SUMMARY")?.text, "Weekly")
        XCTAssertNotNil(events[0].first("RRULE"))
        let override = events[1]
        XCTAssertEqual(override.first("UID")?.value, "weekly")
        XCTAssertEqual(override.first("RECURRENCE-ID")?.parameters["TZID"], "Europe/Moscow")
        XCTAssertEqual(override.first("RECURRENCE-ID")?.value, "20261214T100000")
        XCTAssertNil(override.first("RRULE"))
        XCTAssertEqual(override.first("SUMMARY")?.text, "Weekly (moved)")
        XCTAssertEqual(override.first("DTSTART")?.value, "20261214T090000Z")
        XCTAssertEqual(event.id, occurrence)
    }

    // MARK: - Delete

    func testDeleteSingleEventDeletesTheResource() async throws {
        let server = FakeCalDAVServer()
        await server.answer(status: 204)

        try await client(server).delete(eventID: "/e/one.ics", calendarID: collection)

        let request = try await server.firstRequest()
        XCTAssertEqual(request.httpMethod, "DELETE")
        XCTAssertEqual(request.url?.path, "/e/one.ics")
    }

    func testDeleteOccurrenceAddsExdateAndDropsItsOverride() async throws {
        let server = FakeCalDAVServer()
        await server.answer(status: 200, body: recurringResource.replacingOccurrences(of: "END:VCALENDAR", with: """
        BEGIN:VEVENT
        UID:weekly
        RECURRENCE-ID;TZID=Europe/Moscow:20261221T100000
        DTSTART:20261221T120000Z
        DTEND:20261221T130000Z
        SUMMARY:Weekly (late)
        END:VEVENT
        END:VCALENDAR
        """), etag: "\"v3\"")
        await server.answer(status: 204)
        let occurrence = try await occurrenceID(on: date(2026, 12, 21, 7, 0, in: utc))

        try await client(server).delete(eventID: occurrence, calendarID: collection)

        let requests = await server.requests
        XCTAssertEqual(requests.map(\.httpMethod), ["GET", "PUT"])
        XCTAssertEqual(requests[1].value(forHTTPHeaderField: "If-Match"), "\"v3\"")
        let events = try XCTUnwrap(ICalendar.parse(body(requests[1])).first).components.filter { $0.name == "VEVENT" }
        XCTAssertEqual(events.count, 1)
        let exdate = try XCTUnwrap(events[0].first("EXDATE"))
        XCTAssertEqual(exdate.parameters["TZID"], "Europe/Moscow")
        XCTAssertEqual(exdate.value, "20261221T100000")
    }

    // MARK: - Errors

    func testRejectedKeyIsRenewedOnceAndRetried() async throws {
        let server = FakeCalDAVServer()
        await server.answer(status: 401)
        await server.answer(status: 204)

        try await client(server).delete(eventID: "/e/one.ics", calendarID: collection)

        let keys = await server.requests.map { $0.value(forHTTPHeaderField: "Authorization") }
        XCTAssertEqual(keys, ["OAuth key-1", "OAuth key-2"])
    }

    func testRenewalThatCannotReachYandexIsUnreachable() async {
        let server = FakeCalDAVServer()
        await server.answer(status: 401)
        let key = CalendarAccessKey(current: { "key-1" }, renewed: { _ in throw MailSignInError.unreachable })
        let client = YandexCalDAVClient(transport: server.transport, key: key, accountEmail: "me@yandex.ru", timeZone: moscow)

        await assertThrows(.unreachable) { try await client.calendars() }
    }

    func testServerErrorsMapToCalendarErrors() async {
        let cases: [(Int, OnlineCalendarError)] = [
            (503, .unreachable),
            (429, .unreachable),
            (404, .notFound),
            (410, .notFound),
            (412, .rejected("The event was changed elsewhere. Refresh and try again.")),
            (403, .rejected("Read-only calendar")),
        ]
        for (status, expected) in cases {
            let server = FakeCalDAVServer()
            await server.answer(status: status, body: "Read-only calendar")
            let client = client(server)
            await assertThrows(expected) { try await client.delete(eventID: "/e/one.ics", calendarID: self.collection) }
        }
    }

    func testUnparsableDiscoveryIsUnreachable() async {
        let server = FakeCalDAVServer()
        await server.answer(status: 207, body: "<html>oops")

        await assertThrows(.unreachable) { try await self.client(server).calendars() }
    }

    // MARK: - Helpers

    private var december: DateInterval {
        DateInterval(start: date(2026, 12, 1, 0, 0, in: utc), end: date(2027, 1, 1, 0, 0, in: utc))
    }

    private var recurringResource: String {
        """
        BEGIN:VCALENDAR
        PRODID:-//Yandex//EN
        BEGIN:VTIMEZONE
        TZID:Europe/Moscow
        END:VTIMEZONE
        BEGIN:VEVENT
        UID:weekly
        DTSTART;TZID=Europe/Moscow:20261207T100000
        DTEND;TZID=Europe/Moscow:20261207T110000
        RRULE:FREQ=WEEKLY
        SUMMARY:Weekly
        END:VEVENT
        END:VCALENDAR
        """
    }

    /// The id the client hands out for the occurrence of `/e/weekly.ics`
    /// that starts at `start`, read from an expanded REPORT answer.
    private func occurrenceID(on start: Date) async throws -> String {
        let server = FakeCalDAVServer()
        let stamp = ICalendar.utcStamp(start)
        await server.report(events: [("/e/weekly.ics", """
        BEGIN:VCALENDAR
        BEGIN:VEVENT
        UID:weekly
        RECURRENCE-ID:\(stamp)
        DTSTART:\(stamp)
        DURATION:PT1H
        SUMMARY:Weekly
        END:VEVENT
        END:VCALENDAR
        """)])
        let events = try await client(server).events(calendarID: collection, in: december)
        return try XCTUnwrap(events.first?.id)
    }

    private func client(_ server: FakeCalDAVServer) -> YandexCalDAVClient {
        let key = CalendarAccessKey(current: { "key-1" }, renewed: { _ in "key-2" })
        return YandexCalDAVClient(transport: server.transport, key: key, accountEmail: "me@yandex.ru", timeZone: moscow)
    }

    private func body(_ request: URLRequest) -> String {
        String(decoding: request.httpBody ?? Data(), as: UTF8.self)
    }

    private func component(_ request: URLRequest) -> ICalComponent? {
        ICalendar.parse(body(request)).first?.components.first { $0.name == "VEVENT" }
    }

    private func assertThrows(
        _ expected: OnlineCalendarError,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ work: () async throws -> some Any
    ) async {
        do {
            _ = try await work()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? OnlineCalendarError, expected, file: file, line: line)
        }
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, in zone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
}

/// A scripted CalDAV server: answers requests in order and records them.
private actor FakeCalDAVServer {
    struct Answer {
        let status: Int
        let body: String
        let etag: String?
    }

    private var answers: [Answer] = []
    private(set) var requests: [URLRequest] = []

    nonisolated var transport: MailSignInTransport {
        { request in try await self.handle(request) }
    }

    func answer(status: Int, body: String = "", etag: String? = nil) {
        answers.append(Answer(status: status, body: body, etag: etag))
    }

    /// Principal, home set, then a Depth 1 listing of the home with
    /// `home` as its `<d:response>` elements.
    func discovery(home: String) {
        answer(status: 207, body: multistatus("""
        <d:response><d:href>/</d:href><d:propstat><d:prop>
          <d:current-user-principal><d:href>/principals/users/me%40yandex.ru/</d:href></d:current-user-principal>
        </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
        """))
        answer(status: 207, body: multistatus("""
        <d:response><d:href>/principals/users/me%40yandex.ru/</d:href><d:propstat><d:prop>
          <c:calendar-home-set><d:href>/calendars/me%40yandex.ru/</d:href></c:calendar-home-set>
        </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
        """))
        answer(status: 207, body: multistatus(home))
    }

    /// A calendar-query answer with one resource per entry.
    func report(events: [(href: String, ics: String)]) {
        let responses = events.map { href, ics in
            """
            <d:response><d:href>\(href)</d:href><d:propstat><d:prop>
              <d:getetag>"e1"</d:getetag>
              <c:calendar-data><![CDATA[\(ics)]]></c:calendar-data>
            </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
            """
        }
        answer(status: 207, body: multistatus(responses.joined(separator: "\n")))
    }

    struct NoRequest: Error {}

    func firstRequest() throws -> URLRequest {
        guard let first = requests.first else { throw NoRequest() }
        return first
    }

    private func handle(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard !answers.isEmpty else { throw URLError(.notConnectedToInternet) }
        let next = answers.removeFirst()
        var headers = ["Content-Type": "application/xml"]
        headers["ETag"] = next.etag
        let response = HTTPURLResponse(url: request.url!, statusCode: next.status, httpVersion: "HTTP/1.1", headerFields: headers)!
        return (Data(next.body.utf8), response)
    }

    private func multistatus(_ responses: String) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:x="http://apple.com/ns/ical/">
        \(responses)
        </d:multistatus>
        """
    }
}
