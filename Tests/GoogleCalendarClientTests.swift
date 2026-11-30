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
}
