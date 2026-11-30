import XCTest

/// The Microsoft Graph calendar client, driven through its HTTP port: a fake
/// transport records each request and answers with canned Graph JSON, shaped
/// like the examples on learn.microsoft.com.
final class MicrosoftCalendarClientTests: XCTestCase {
    /// One canned answer: a status and a body.
    private struct Answer: Sendable {
        let status: Int
        let body: String

        static func ok(_ body: String) -> Answer { Answer(status: 200, body: body) }
    }

    /// Answers requests in order and records them; the transport is called
    /// off the test's own task, hence the actor.
    private actor Graph {
        private var answers: [Answer]
        private(set) var requests: [URLRequest] = []

        init(_ answers: [Answer]) { self.answers = answers }

        func answer(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
            requests.append(request)
            guard !answers.isEmpty, let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: answers[0].status, httpVersion: "HTTP/1.1", headerFields: nil)
            else { throw URLError(.badServerResponse) }
            return (Data(answers.removeFirst().body.utf8), response)
        }
    }

    /// Hands out "key-1", renews to "key-2"; or fails renewal as told.
    private actor Keys {
        private(set) var renewals = 0
        let renewal: Error?

        init(renewal: Error? = nil) { self.renewal = renewal }

        func renew() throws -> String {
            renewals += 1
            if let renewal { throw renewal }
            return "key-2"
        }
    }

    private static let berlin = TimeZone(identifier: "Europe/Berlin")!

    private func client(_ graph: Graph, keys: Keys = Keys(), timeZone: TimeZone = berlin) -> MicrosoftCalendarClient {
        MicrosoftCalendarClient(
            transport: { try await graph.answer($0) },
            key: CalendarAccessKey(current: { "key-1" }, renewed: { _ in try await keys.renew() }),
            timeZone: timeZone
        )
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

    private static func query(_ request: URLRequest) -> [String: String] {
        let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
    }

    private static func json(_ request: URLRequest) -> [String: Any] {
        guard let body = request.httpBody, let object = try? JSONSerialization.jsonObject(with: body) else { return [:] }
        return object as? [String: Any] ?? [:]
    }

    private static func date(_ text: String, in zone: TimeZone = berlin) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)!
    }

    // MARK: - Calendars

    func testCalendarsMapAcrossPages() async throws {
        let graph = Graph([
            .ok("""
            {"value": [
              {"id": "cal-1", "name": "Calendar", "color": "auto", "hexColor": "#e3008c",
               "canEdit": true, "isDefaultCalendar": true},
              {"id": "cal-2", "name": "Holidays", "color": "lightGreen", "hexColor": "",
               "canEdit": false, "isDefaultCalendar": false}
            ],
             "@odata.nextLink": "https://graph.microsoft.com/v1.0/me/calendars?$skip=2"}
            """),
            .ok("""
            {"value": [{"id": "cal-3", "name": "Birthdays", "color": "auto", "canEdit": false}]}
            """),
        ])

        let calendars = try await client(graph).calendars()

        XCTAssertEqual(calendars, [
            RemoteCalendar(id: "cal-1", title: "Calendar", colorHex: "#E3008C", isWritable: true, isPrimary: true),
            RemoteCalendar(id: "cal-2", title: "Holidays", colorHex: "#87D28E", isWritable: false, isPrimary: false),
            RemoteCalendar(id: "cal-3", title: "Birthdays", colorHex: nil, isWritable: false, isPrimary: false),
        ])
        let requests = await graph.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[0].url?.path, "/v1.0/me/calendars")
        XCTAssertEqual(requests[0].httpMethod, "GET")
        XCTAssertEqual(requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer key-1")
        XCTAssertEqual(requests[1].url?.absoluteString, "https://graph.microsoft.com/v1.0/me/calendars?$skip=2")
    }

    // MARK: - Events

    private static let week = DateInterval(start: date("2026-12-01 00:00"), end: date("2026-12-08 00:00"))

    private static func page(_ events: [String], next: String? = nil) -> Answer {
        let link = next.map { #", "@odata.nextLink": "\#($0)""# } ?? ""
        return .ok(#"{"value": [\#(events.joined(separator: ","))]\#(link)}"#)
    }

    /// A Graph event with the fields the client selects; `extra` adds more.
    private static func event(
        id: String = "ev-1",
        subject: String = "Design review",
        start: String = "2026-12-02T09:00:00.0000000",
        end: String = "2026-12-02T10:00:00.0000000",
        zone: String = "UTC",
        isAllDay: Bool = false,
        isOrganizer: Bool = true,
        isCancelled: Bool = false,
        extra: String = ""
    ) -> String {
        """
        {"id": "\(id)", "subject": "\(subject)", "isAllDay": \(isAllDay), "isCancelled": \(isCancelled),
         "isOrganizer": \(isOrganizer),
         "start": {"dateTime": "\(start)", "timeZone": "\(zone)"},
         "end": {"dateTime": "\(end)", "timeZone": "\(zone)"},
         "webLink": "https://outlook.live.com/owa/?itemid=\(id)&exvsurl=1&path=/calendar/item"\(extra)}
        """
    }

    func testEventsAskTheCalendarViewInUTCWithTextBodies() async throws {
        let graph = Graph([Self.page([])])

        _ = try await client(graph).events(calendarID: "AAMk/a+b=", in: Self.week)

        let requests = await graph.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(
            request.url?.absoluteString.components(separatedBy: "?").first,
            "https://graph.microsoft.com/v1.0/me/calendars/AAMk%2Fa%2Bb%3D/calendarView"
        )
        let query = Self.query(request)
        XCTAssertEqual(query["startDateTime"], "2026-11-30T23:00:00Z")
        XCTAssertEqual(query["endDateTime"], "2026-12-07T23:00:00Z")
        XCTAssertNotNil(query["$select"])
        XCTAssertNotNil(query["$top"])
        let prefer = request.value(forHTTPHeaderField: "Prefer") ?? ""
        XCTAssertTrue(prefer.contains(#"outlook.timezone="UTC""#), prefer)
        XCTAssertTrue(prefer.contains(#"outlook.body-content-type="text""#), prefer)
    }

    func testTimedEventMapsFromUTC() async throws {
        let graph = Graph([Self.page([Self.event(extra: """
        , "location": {"displayName": "Room 4"}, "body": {"contentType": "text", "content": "Agenda\\r\\n"}
        """)])])

        let events = try await client(graph).events(calendarID: "cal-1", in: Self.week)

        XCTAssertEqual(events, [RemoteEvent(
            id: "ev-1", calendarID: "cal-1", title: "Design review",
            start: Self.date("2026-12-02 10:00"), end: Self.date("2026-12-02 11:00"), isAllDay: false,
            location: "Room 4", notes: "Agenda", url: nil, joinURL: nil, attendees: [], isOwn: true,
            pageURL: URL(string: "https://outlook.live.com/owa/?itemid=ev-1&exvsurl=1&path=/calendar/item")
        )])
    }

    /// Graph returns an all-day event as midnight in whatever zone was asked
    /// for; read in UTC it must still cover the local days, not shift by
    /// the offset.
    func testAllDayEventLandsOnLocalMidnights() async throws {
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        let graph = Graph([Self.page([Self.event(
            start: "2026-12-03T00:00:00.0000000", end: "2026-12-05T00:00:00.0000000", isAllDay: true
        )])])

        let events = try await client(graph, timeZone: tokyo).events(calendarID: "cal-1", in: Self.week)
        let event = try XCTUnwrap(events.first)

        XCTAssertTrue(event.isAllDay)
        XCTAssertEqual(event.start, Self.date("2026-12-03 00:00", in: tokyo))
        XCTAssertEqual(event.end, Self.date("2026-12-05 00:00", in: tokyo))
    }

    func testAttendeesCarryTheirAnswersAndTheOrganizer() async throws {
        let graph = Graph([Self.page([Self.event(isOrganizer: false, extra: """
        , "organizer": {"emailAddress": {"name": "Priya Nair", "address": "priya@contoso.com"}},
          "attendees": [
            {"type": "required", "status": {"response": "accepted"}, "emailAddress": {"name": "Adele Vance", "address": "adele@contoso.com"}},
            {"type": "required", "status": {"response": "declined"}, "emailAddress": {"name": "", "address": "ben@contoso.com"}},
            {"type": "optional", "status": {"response": "tentativelyAccepted"}, "emailAddress": {"name": "Cy", "address": "cy@contoso.com"}},
            {"type": "required", "status": {"response": "notResponded"}, "emailAddress": {"name": "Dee", "address": "dee@contoso.com"}},
            {"type": "required", "status": {"response": "none"}, "emailAddress": {"name": "Eve", "address": "eve@contoso.com"}}
          ]
        """)])])

        let events = try await client(graph).events(calendarID: "cal-1", in: Self.week)
        let event = try XCTUnwrap(events.first)

        XCTAssertFalse(event.isOwn, "someone else's invite is read-only")
        XCTAssertEqual(event.attendees, [
            .init(name: "Priya Nair", email: "priya@contoso.com", status: .accepted, isOrganizer: true, isCurrentUser: false),
            .init(name: "Adele Vance", email: "adele@contoso.com", status: .accepted, isOrganizer: false, isCurrentUser: false),
            .init(name: "", email: "ben@contoso.com", status: .declined, isOrganizer: false, isCurrentUser: false),
            .init(name: "Cy", email: "cy@contoso.com", status: .tentative, isOrganizer: false, isCurrentUser: false),
            .init(name: "Dee", email: "dee@contoso.com", status: .pending, isOrganizer: false, isCurrentUser: false),
            .init(name: "Eve", email: "eve@contoso.com", status: .pending, isOrganizer: false, isCurrentUser: false),
        ])
    }

    func testOwnMeetingMarksTheOrganizerAsTheCurrentUser() async throws {
        let graph = Graph([Self.page([Self.event(isOrganizer: true, extra: """
        , "organizer": {"emailAddress": {"name": "Me", "address": "me@outlook.com"}},
          "attendees": [
            {"status": {"response": "organizer"}, "emailAddress": {"name": "Me", "address": "ME@outlook.com"}},
            {"status": {"response": "accepted"}, "emailAddress": {"name": "Adele", "address": "adele@contoso.com"}}
          ]
        """)])])

        let events = try await client(graph).events(calendarID: "cal-1", in: Self.week)
        let event = try XCTUnwrap(events.first)

        XCTAssertTrue(event.isOwn)
        XCTAssertEqual(event.attendees, [
            .init(name: "Me", email: "ME@outlook.com", status: .accepted, isOrganizer: true, isCurrentUser: true),
            .init(name: "Adele", email: "adele@contoso.com", status: .accepted, isOrganizer: false, isCurrentUser: false),
        ])
    }

    func testJoinLinkPrefersTheTeamsMeetingThenTheOldURLThenTheText() async throws {
        let teams = "https://teams.microsoft.com/l/meetup-join/19%3ameeting_abc%40thread.v2/0"
        let graph = Graph([Self.page([
            Self.event(id: "teams", extra: #", "onlineMeeting": {"joinUrl": "\#(teams)"}, "location": {"displayName": "https://zoom.us/j/1"}"#),
            Self.event(id: "skype", extra: #", "onlineMeeting": null, "onlineMeetingUrl": "https://meet.lync.com/x/y""#),
            Self.event(id: "zoom", extra: #", "body": {"contentType": "text", "content": "Join: https://zoom.us/j/42 thanks"}"#),
            Self.event(id: "none"),
        ])])

        let events = try await client(graph).events(calendarID: "cal-1", in: Self.week)

        XCTAssertEqual(events.map(\.joinURL), [
            URL(string: teams), URL(string: "https://meet.lync.com/x/y"), URL(string: "https://zoom.us/j/42"), nil,
        ])
    }

    func testRecurringOccurrencesAcrossPagesAreAllReadAndCancelledOnesSkipped() async throws {
        let next = "https://graph.microsoft.com/v1.0/me/calendars/cal-1/calendarView?startDateTime=x&$skip=2"
        let graph = Graph([
            Self.page([
                Self.event(id: "occ-1", start: "2026-12-01T08:00:00.0000000", end: "2026-12-01T08:15:00.0000000",
                           extra: #", "type": "occurrence", "seriesMasterId": "master""#),
                Self.event(id: "occ-2", start: "2026-12-02T08:00:00.0000000", end: "2026-12-02T08:15:00.0000000",
                           extra: #", "type": "occurrence", "seriesMasterId": "master""#),
            ], next: next),
            Self.page([
                Self.event(id: "occ-3", start: "2026-12-03T08:00:00.0000000", end: "2026-12-03T08:15:00.0000000",
                           extra: #", "type": "exception", "seriesMasterId": "master""#),
                Self.event(id: "gone", isCancelled: true),
            ]),
        ])

        let events = try await client(graph).events(calendarID: "cal-1", in: Self.week)

        XCTAssertEqual(events.map(\.id), ["occ-1", "occ-2", "occ-3"])
        XCTAssertEqual(events.map(\.start), [
            Self.date("2026-12-01 09:00"), Self.date("2026-12-02 09:00"), Self.date("2026-12-03 09:00"),
        ])
        let requests = await graph.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[1].url?.absoluteString, next)
        XCTAssertEqual(requests[1].value(forHTTPHeaderField: "Prefer"), requests[0].value(forHTTPHeaderField: "Prefer"))
    }
}
