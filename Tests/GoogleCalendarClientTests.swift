import XCTest

/// The Google Calendar client over the HTTP port: a fake transport records
/// each request and answers with canned bodies shaped like Google Calendar
/// API v3 answers, trimmed to what matters.
final class GoogleCalendarClientTests: XCTestCase {
    /// One canned answer.
    private struct Answer: Sendable {
        var status = 200
        var body = "{}"
    }

    /// Records what the client sent and plays Google. The transport is
    /// called off the test's own task, hence the actor.
    private actor FakeGoogle {
        private(set) var requests: [URLRequest] = []
        private var queue: [Answer]

        init(_ answers: [Answer]) {
            queue = answers
        }

        func answer(_ request: URLRequest) -> Answer {
            requests.append(request)
            return queue.isEmpty ? Answer(status: 500, body: "") : queue.removeFirst()
        }
    }

    private actor KeyLog {
        private(set) var renewals: [String] = []

        func renewed(_ rejected: String) { renewals.append(rejected) }
    }

    private static let moscow = TimeZone(identifier: "Europe/Moscow")!

    private static let workingKey = CalendarAccessKey(
        current: { "key-1" },
        renewed: { _ in "key-2" }
    )

    private func client(
        _ google: FakeGoogle,
        key: CalendarAccessKey = GoogleCalendarClientTests.workingKey,
        offline: Bool = false
    ) -> GoogleCalendarClient {
        GoogleCalendarClient(transport: { request in
            if offline { throw URLError(.notConnectedToInternet) }
            let answer = await google.answer(request)
            guard let url = request.url,
                  let response = HTTPURLResponse(
                      url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: nil
                  )
            else { throw URLError(.badURL) }
            return (Data(answer.body.utf8), response)
        }, key: key, timeZone: Self.moscow)
    }

    private func assertThrows<T: Sendable>(
        _ expected: OnlineCalendarError,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ call: () async throws -> T
    ) async {
        do {
            _ = try await call()
            XCTFail("expected \(expected), but the call returned", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? OnlineCalendarError, expected, file: file, line: line)
        }
    }

    private static func query(of request: URLRequest) -> [String: String] {
        let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
    }

    private static func json(of request: URLRequest) -> [String: Any] {
        guard let body = request.httpBody,
              let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        else { return [:] }
        return object
    }

    private static func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    // MARK: - Calendars

    func testCalendarsMapColourWritabilityAndPrimaryAcrossPages() async throws {
        let google = FakeGoogle([
            Answer(body: """
            {"kind": "calendar#calendarList", "nextPageToken": "page-2", "items": [
              {"id": "me@gmail.com", "summary": "me@gmail.com", "backgroundColor": "#9fe1e7",
               "accessRole": "owner", "primary": true},
              {"id": "family123@group.calendar.google.com", "summary": "Family", "summaryOverride": "Home",
               "backgroundColor": "#f83a22", "accessRole": "writer"}
            ]}
            """),
            Answer(body: """
            {"kind": "calendar#calendarList", "items": [
              {"id": "en.russian#holiday@group.v.calendar.google.com", "summary": "Holidays in Russia",
               "backgroundColor": "#16a765", "accessRole": "reader"},
              {"id": "boss@example.com", "summary": "Boss", "accessRole": "freeBusyReader"}
            ]}
            """),
        ])

        let calendars = try await client(google).calendars()

        XCTAssertEqual(calendars, [
            RemoteCalendar(id: "me@gmail.com", title: "me@gmail.com", colorHex: "#9FE1E7", isWritable: true, isPrimary: true),
            RemoteCalendar(
                id: "family123@group.calendar.google.com", title: "Home", colorHex: "#F83A22",
                isWritable: true, isPrimary: false
            ),
            RemoteCalendar(
                id: "en.russian#holiday@group.v.calendar.google.com", title: "Holidays in Russia",
                colorHex: "#16A765", isWritable: false, isPrimary: false
            ),
        ])
        let requests = await google.requests
        guard requests.count == 2 else { return XCTFail("expected two pages, got \(requests.count) requests") }
        XCTAssertEqual(requests[0].httpMethod, "GET")
        XCTAssertEqual(requests[0].url?.path, "/calendar/v3/users/me/calendarList")
        XCTAssertEqual(requests[0].url?.host, "www.googleapis.com")
        XCTAssertNil(Self.query(of: requests[0])["pageToken"])
        XCTAssertEqual(Self.query(of: requests[1])["pageToken"], "page-2")
        XCTAssertEqual(requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer key-1")
    }

    // MARK: - Events

    private static let december = DateInterval(
        start: date("2026-11-30T21:00:00Z"), end: date("2026-12-07T21:00:00Z")
    )

    private func events(_ body: String, calendarID: String = "me@gmail.com") async throws -> [RemoteEvent] {
        try await client(FakeGoogle([Answer(body: body)])).events(calendarID: calendarID, in: Self.december)
    }

    func testTimedEventKeepsItsOffsetAndFields() async throws {
        let events = try await events("""
        {"items": [{"id": "ev1", "status": "confirmed", "summary": "Standup",
          "htmlLink": "https://www.google.com/calendar/event?eid=ZXYx",
          "location": "Room 4", "description": "Agenda first",
          "start": {"dateTime": "2026-12-01T10:00:00+03:00", "timeZone": "Europe/Moscow"},
          "end": {"dateTime": "2026-12-01T09:30:00+01:00", "timeZone": "Europe/Berlin"},
          "creator": {"email": "me@gmail.com", "self": true},
          "organizer": {"email": "me@gmail.com", "self": true}}]}
        """)

        XCTAssertEqual(events, [
            RemoteEvent(
                id: "ev1", calendarID: "me@gmail.com", title: "Standup",
                start: Self.date("2026-12-01T07:00:00Z"), end: Self.date("2026-12-01T08:30:00Z"),
                isAllDay: false, location: "Room 4", notes: "Agenda first", url: nil, joinURL: nil,
                attendees: [], isOwn: true,
                pageURL: URL(string: "https://www.google.com/calendar/event?eid=ZXYx")
            ),
        ])
    }

    func testAllDayEventRunsFromLocalMidnightToMidnightAfterTheLastDay() async throws {
        let events = try await events("""
        {"items": [{"id": "trip", "start": {"date": "2026-12-02"}, "end": {"date": "2026-12-04"}}]}
        """)

        let event = try XCTUnwrap(events.first)
        XCTAssertTrue(event.isAllDay)
        // Moscow is UTC+3: local midnight of 2 December, and of 4 December
        // after the last day, 3 December.
        XCTAssertEqual(event.start, Self.date("2026-12-01T21:00:00Z"))
        XCTAssertEqual(event.end, Self.date("2026-12-03T21:00:00Z"))
        XCTAssertEqual(event.title, "", "an untitled event keeps an empty title")
        XCTAssertTrue(event.isOwn, "nobody organises it")
    }

    func testAttendeesKeepTheirAnswersAndAnInviteIsNotOwn() async throws {
        let events = try await events("""
        {"items": [{"id": "invite", "summary": "Review",
          "start": {"dateTime": "2026-12-01T15:00:00Z"}, "end": {"dateTime": "2026-12-01T16:00:00Z"},
          "organizer": {"email": "boss@example.com", "displayName": "Boss"},
          "attendees": [
            {"email": "boss@example.com", "displayName": "Boss", "organizer": true, "responseStatus": "accepted"},
            {"email": "me@gmail.com", "self": true, "responseStatus": "needsAction"},
            {"email": "ann@example.com", "displayName": "Ann", "responseStatus": "declined"},
            {"email": "bob@example.com", "responseStatus": "tentative"},
            {"email": "room@resource.calendar.google.com", "responseStatus": "something-new"}
          ]}]}
        """)

        let event = try XCTUnwrap(events.first)
        XCTAssertFalse(event.isOwn)
        XCTAssertEqual(event.attendees, [
            .init(name: "Boss", email: "boss@example.com", status: .accepted, isOrganizer: true, isCurrentUser: false),
            .init(name: "", email: "me@gmail.com", status: .pending, isOrganizer: false, isCurrentUser: true),
            .init(name: "Ann", email: "ann@example.com", status: .declined, isOrganizer: false, isCurrentUser: false),
            .init(name: "", email: "bob@example.com", status: .tentative, isOrganizer: false, isCurrentUser: false),
            .init(
                name: "", email: "room@resource.calendar.google.com", status: .unknown,
                isOrganizer: false, isCurrentUser: false
            ),
        ])
    }

    func testAnEventICreatedOnAnotherOrganizersCopyIsOwn() async throws {
        let events = try await events("""
        {"items": [{"id": "mine", "start": {"dateTime": "2026-12-01T15:00:00Z"}, "end": {"dateTime": "2026-12-01T16:00:00Z"},
          "creator": {"email": "me@gmail.com", "self": true},
          "organizer": {"email": "team@group.calendar.google.com", "displayName": "Team"}}]}
        """)

        XCTAssertEqual(events.first?.isOwn, true)
    }

    func testMeetLinkComesFromConferenceDataThenHangoutLinkThenText() async throws {
        let events = try await events("""
        {"items": [
          {"id": "conf", "start": {"dateTime": "2026-12-01T10:00:00Z"}, "end": {"dateTime": "2026-12-01T11:00:00Z"},
           "hangoutLink": "https://meet.google.com/old-link",
           "conferenceData": {"entryPoints": [
             {"entryPointType": "phone", "uri": "tel:+1-555-0100"},
             {"entryPointType": "video", "uri": "https://meet.google.com/abc-defg-hij"}
           ]}},
          {"id": "hangout", "start": {"dateTime": "2026-12-01T12:00:00Z"}, "end": {"dateTime": "2026-12-01T13:00:00Z"},
           "hangoutLink": "https://meet.google.com/xyz-abcd-efg"},
          {"id": "zoom", "start": {"dateTime": "2026-12-01T14:00:00Z"}, "end": {"dateTime": "2026-12-01T15:00:00Z"},
           "description": "Join: <a href='https://zoom.us/j/123'>https://zoom.us/j/123</a><br>Bring notes &amp; slides",
           "source": {"title": "Ticket", "url": "https://tracker.example.com/T-1"}}
        ]}
        """)

        XCTAssertEqual(events.map(\.joinURL), [
            URL(string: "https://meet.google.com/abc-defg-hij"),
            URL(string: "https://meet.google.com/xyz-abcd-efg"),
            URL(string: "https://zoom.us/j/123"),
        ])
        XCTAssertEqual(events.last?.notes, "Join: https://zoom.us/j/123\nBring notes & slides")
        XCTAssertEqual(events.last?.url, URL(string: "https://tracker.example.com/T-1"))
    }

    func testRecurringOccurrencesAreExpandedAndCancelledOnesSkipped() async throws {
        let google = FakeGoogle([Answer(body: """
        {"items": [
          {"id": "weekly_20261201T070000Z", "recurringEventId": "weekly", "summary": "Weekly",
           "start": {"dateTime": "2026-12-01T10:00:00+03:00", "timeZone": "Europe/Moscow"},
           "end": {"dateTime": "2026-12-01T11:00:00+03:00", "timeZone": "Europe/Moscow"}},
          {"id": "weekly_20261208T070000Z", "recurringEventId": "weekly", "status": "cancelled"},
          {"id": "weekly_20261215T070000Z", "recurringEventId": "weekly", "summary": "Weekly",
           "start": {"dateTime": "2026-12-15T10:00:00+03:00"}, "end": {"dateTime": "2026-12-15T11:00:00+03:00"}}
        ]}
        """)])

        let events = try await client(google).events(
            calendarID: "en.russian#holiday@group.v.calendar.google.com", in: Self.december
        )

        XCTAssertEqual(events.map(\.id), ["weekly_20261201T070000Z", "weekly_20261215T070000Z"])
        XCTAssertEqual(events.map(\.start), [Self.date("2026-12-01T07:00:00Z"), Self.date("2026-12-15T07:00:00Z")])
        let requests = await google.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(
            request.url?.absoluteString.components(separatedBy: "?").first,
            "https://www.googleapis.com/calendar/v3/calendars/en.russian%23holiday%40group.v.calendar.google.com/events"
        )
        let query = Self.query(of: request)
        XCTAssertEqual(query["singleEvents"], "true")
        XCTAssertEqual(query["timeMin"], "2026-11-30T21:00:00Z")
        XCTAssertEqual(query["timeMax"], "2026-12-07T21:00:00Z")
        XCTAssertNotNil(query["maxResults"])
    }

    func testEventsAreReadAcrossPages() async throws {
        let google = FakeGoogle([
            Answer(body: """
            {"nextPageToken": "next", "items": [
              {"id": "a", "start": {"dateTime": "2026-12-01T10:00:00Z"}, "end": {"dateTime": "2026-12-01T11:00:00Z"}}]}
            """),
            Answer(body: """
            {"items": [
              {"id": "b", "start": {"dateTime": "2026-12-02T10:00:00.000Z"}, "end": {"dateTime": "2026-12-02T11:00:00.000Z"}}]}
            """),
        ])

        let events = try await client(google).events(calendarID: "me@gmail.com", in: Self.december)

        XCTAssertEqual(events.map(\.id), ["a", "b"])
        let requests = await google.requests
        XCTAssertEqual(requests.map { Self.query(of: $0)["pageToken"] }, [nil, "next"])
        XCTAssertEqual(requests.map { Self.query(of: $0)["singleEvents"] }, ["true", "true"])
    }

    // MARK: - Keys and errors

    private static let invalidCredentials = Answer(status: 401, body: """
    {"error": {"code": 401, "message": "Invalid Credentials",
      "errors": [{"domain": "global", "reason": "authError", "message": "Invalid Credentials"}]}}
    """)

    private static func googleError(_ status: Int, reason: String, message: String) -> Answer {
        Answer(status: status, body: """
        {"error": {"code": \(status), "message": "\(message)",
          "errors": [{"domain": "calendar", "reason": "\(reason)", "message": "\(message)"}]}}
        """)
    }

    func testARejectedKeyIsRenewedOnceAndTheRequestRetried() async throws {
        let log = KeyLog()
        let key = CalendarAccessKey(current: { "key-1" }, renewed: { rejected in
            await log.renewed(rejected)
            return "key-2"
        })
        let google = FakeGoogle([Self.invalidCredentials, Answer(body: #"{"items": []}"#)])

        let calendars = try await client(google, key: key).calendars()

        XCTAssertEqual(calendars, [])
        let renewals = await log.renewals
        XCTAssertEqual(renewals, ["key-1"])
        let requests = await google.requests
        XCTAssertEqual(requests.map { $0.value(forHTTPHeaderField: "Authorization") }, ["Bearer key-1", "Bearer key-2"])
        XCTAssertEqual(Set(requests.compactMap(\.url)).count, 1, "the same request is sent again")
    }

    func testTheRenewedKeyRefusedTooMeansAccessIsRevoked() async {
        let google = FakeGoogle([Self.invalidCredentials, Self.invalidCredentials])

        await assertThrows(.accessRevoked) { try await self.client(google).calendars() }
    }

    func testRenewalThatCannotReachGoogleIsUnreachableNotRevoked() async {
        let key = CalendarAccessKey(current: { "key-1" }, renewed: { _ in throw MailSignInError.unreachable })
        let google = FakeGoogle([Self.invalidCredentials])

        await assertThrows(.unreachable) { try await self.client(google, key: key).calendars() }
    }

    func testGooglesReasonReachesTheForm() async {
        let google = FakeGoogle([
            Self.googleError(400, reason: "timeRangeEmpty", message: "The specified time range is empty."),
            Self.googleError(
                403, reason: "forbiddenForNonOrganizer",
                message: "Shared properties can only be changed by the organizer of the event."
            ),
        ])
        let client = client(google)

        await assertThrows(.rejected("The specified time range is empty.")) {
            try await client.events(calendarID: "me@gmail.com", in: Self.december)
        }
        await assertThrows(.rejected("Shared properties can only be changed by the organizer of the event.")) {
            try await client.delete(eventID: "ev1", calendarID: "me@gmail.com")
        }
    }

    func testRateLimitsAndServerTroubleAreUnreachable() async {
        let google = FakeGoogle([
            Self.googleError(403, reason: "rateLimitExceeded", message: "Rate Limit Exceeded"),
            Self.googleError(403, reason: "userRateLimitExceeded", message: "User Rate Limit Exceeded"),
            Self.googleError(429, reason: "rateLimitExceeded", message: "Rate Limit Exceeded"),
            Answer(status: 503, body: "<html>Service Unavailable</html>"),
            Answer(status: 403, body: "<html>Forbidden</html>"),
            Answer(status: 200, body: "<html>captive portal</html>"),
        ])
        let client = client(google)

        for _ in 0..<6 {
            await assertThrows(.unreachable) { try await client.calendars() }
        }
    }

    func testNoAnswerIsUnreachable() async {
        await assertThrows(.unreachable) { try await self.client(FakeGoogle([]), offline: true).calendars() }
    }

    func testAGoneEventIsNotFound() async {
        let google = FakeGoogle([
            Self.googleError(404, reason: "notFound", message: "Not Found"),
            Self.googleError(410, reason: "deleted", message: "Resource has been deleted"),
        ])
        let client = client(google)

        await assertThrows(.notFound) { try await client.delete(eventID: "ev1", calendarID: "me@gmail.com") }
        await assertThrows(.notFound) { try await client.delete(eventID: "ev1", calendarID: "me@gmail.com") }
    }

}

// MARK: - Writing

extension GoogleCalendarClientTests {

    private static let createdTimed = Answer(body: """
    {"id": "new1", "status": "confirmed", "summary": "Lunch", "location": "Cafe",
     "htmlLink": "https://www.google.com/calendar/event?eid=bmV3MQ",
     "start": {"dateTime": "2026-12-01T13:00:00+03:00", "timeZone": "Europe/Moscow"},
     "end": {"dateTime": "2026-12-01T14:00:00+03:00", "timeZone": "Europe/Moscow"},
     "creator": {"email": "me@gmail.com", "self": true}, "organizer": {"email": "me@gmail.com", "self": true}}
    """)

    func testCreatingATimedEventPostsItsTimesInItsZone() async throws {
        let google = FakeGoogle([Self.createdTimed])
        let draft = RemoteEventDraft(
            title: "Lunch", start: Self.date("2026-12-01T10:00:00Z"), end: Self.date("2026-12-01T11:00:00Z"),
            isAllDay: false, location: "Cafe", notes: "Bring cards", url: URL(string: "https://example.com/menu"),
            timeZone: "Europe/Moscow"
        )

        let event = try await client(google).create(draft, calendarID: "me@gmail.com")

        XCTAssertEqual(event.id, "new1")
        XCTAssertEqual(event.calendarID, "me@gmail.com")
        XCTAssertEqual(event.start, Self.date("2026-12-01T10:00:00Z"))
        let requests = await google.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://www.googleapis.com/calendar/v3/calendars/me%40gmail.com/events")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = Self.json(of: request)
        XCTAssertEqual(body["summary"] as? String, "Lunch")
        XCTAssertEqual(body["location"] as? String, "Cafe")
        XCTAssertEqual(body["description"] as? String, "Bring cards")
        XCTAssertEqual(body["start"] as? [String: String], ["dateTime": "2026-12-01T13:00:00+03:00", "timeZone": "Europe/Moscow"])
        XCTAssertEqual(body["end"] as? [String: String], ["dateTime": "2026-12-01T14:00:00+03:00", "timeZone": "Europe/Moscow"])
        XCTAssertEqual(
            body["source"] as? [String: String],
            ["url": "https://example.com/menu", "title": "https://example.com/menu"]
        )
    }

    func testCreatingAnAllDayEventSendsDatesWithTheDayAfterTheLastAsEnd() async throws {
        let google = FakeGoogle([Answer(body: """
        {"id": "trip", "summary": "Trip", "start": {"date": "2026-12-02"}, "end": {"date": "2026-12-04"}}
        """)])
        // 2 and 3 December, as Moscow midnights.
        let draft = RemoteEventDraft(
            title: "Trip", start: Self.date("2026-12-01T21:00:00Z"), end: Self.date("2026-12-02T21:00:00Z"),
            isAllDay: true, location: nil, notes: nil, url: nil, timeZone: "Europe/Moscow"
        )

        let event = try await client(google).create(draft, calendarID: "me@gmail.com")

        XCTAssertEqual(event.end, Self.date("2026-12-03T21:00:00Z"))
        let requests = await google.requests
        let body = Self.json(of: try XCTUnwrap(requests.first))
        XCTAssertEqual(body["start"] as? [String: String], ["date": "2026-12-02"])
        XCTAssertEqual(body["end"] as? [String: String], ["date": "2026-12-04"])
        XCTAssertNil(body["location"])
        XCTAssertNil(body["description"])
        XCTAssertNil(body["source"])
    }

    func testEditingPatchesThatOccurrenceAndClearsRemovedFields() async throws {
        let google = FakeGoogle([Self.createdTimed])
        let draft = RemoteEventDraft(
            title: "Weekly", start: Self.date("2026-12-02T00:00:00Z"), end: Self.date("2026-12-02T00:00:00Z"),
            isAllDay: true, location: "  ", notes: nil, url: nil, timeZone: "Europe/Moscow"
        )

        _ = try await client(google).update(
            eventID: "weekly_20261201T070000Z", calendarID: "family#1@group.calendar.google.com", with: draft
        )

        let requests = await google.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.httpMethod, "PATCH")
        XCTAssertEqual(
            request.url?.absoluteString,
            "https://www.googleapis.com/calendar/v3/calendars/family%231%40group.calendar.google.com/events/weekly_20261201T070000Z"
        )
        let body = Self.json(of: request)
        XCTAssertEqual(body["summary"] as? String, "Weekly")
        XCTAssertTrue(body["location"] is NSNull)
        XCTAssertTrue(body["description"] is NSNull)
        // Only the creator may change `source`; an edit without a link
        // leaves it alone.
        XCTAssertNil(body["source"])
        // A timed occurrence turned all-day: its time fields are cleared.
        let start = try XCTUnwrap(body["start"] as? [String: Any])
        XCTAssertEqual(start["date"] as? String, "2026-12-02")
        XCTAssertTrue(start["dateTime"] is NSNull)
        XCTAssertTrue(start["timeZone"] is NSNull)
        let end = try XCTUnwrap(body["end"] as? [String: Any])
        XCTAssertEqual(end["date"] as? String, "2026-12-03")
    }

    func testEditingATimedEventClearsItsDate() async throws {
        let google = FakeGoogle([Self.createdTimed])
        let draft = RemoteEventDraft(
            title: "Lunch", start: Self.date("2026-12-01T10:00:00Z"), end: Self.date("2026-12-01T11:00:00Z"),
            isAllDay: false, location: "Cafe", notes: nil, url: nil, timeZone: "Europe/Moscow"
        )

        _ = try await client(google).update(eventID: "new1", calendarID: "me@gmail.com", with: draft)

        let requests = await google.requests
        let body = Self.json(of: try XCTUnwrap(requests.first))
        let start = try XCTUnwrap(body["start"] as? [String: Any])
        XCTAssertEqual(start["dateTime"] as? String, "2026-12-01T13:00:00+03:00")
        XCTAssertEqual(start["timeZone"] as? String, "Europe/Moscow")
        XCTAssertTrue(start["date"] is NSNull)
        XCTAssertEqual(body["location"] as? String, "Cafe")
    }

    func testDeletingSendsDeleteForThatOccurrence() async throws {
        let google = FakeGoogle([Answer(status: 204, body: "")])

        try await client(google).delete(eventID: "weekly_20261208T070000Z", calendarID: "me@gmail.com")

        let requests = await google.requests
        XCTAssertEqual(requests.map(\.httpMethod), ["DELETE"])
        XCTAssertEqual(
            requests.first?.url?.absoluteString,
            "https://www.googleapis.com/calendar/v3/calendars/me%40gmail.com/events/weekly_20261208T070000Z"
        )
    }
}
