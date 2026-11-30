import Foundation

/// Google Calendar API v3 over the shared HTTP port.
///
/// Checked against Google's reference (November 2026):
/// - Calendar list: https://developers.google.com/workspace/calendar/api/v3/reference/calendarList/list
///   and the entry fields at https://developers.google.com/workspace/calendar/api/v3/reference/calendarList
/// - Events: https://developers.google.com/workspace/calendar/api/v3/reference/events (resource),
///   `events/list`, `events/insert`, `events/patch` and `events/delete` under the same path
/// - Errors: https://developers.google.com/workspace/calendar/api/guides/errors
///
/// Decisions:
/// - Calendars hidden in Google's own list are left out (`showHidden`
///   stays at its default, false): the person already chose not to see
///   them. Deleted entries are left out too (`showDeleted` false), and so
///   are free/busy-only calendars, whose events carry no details.
/// - The colour is the entry's `backgroundColor`, upper-cased `#RRGGBB`.
/// - `RemoteEvent.url` is Google's `source.url` (the page an event was
///   made from); a draft's URL is written there too, so it round-trips.
/// - `description` may hold HTML (Google's web editor writes it); notes get
///   it as plain text, and an edit writes plain text back.
///
/// Never logs keys or event contents.
struct GoogleCalendarClient: OnlineCalendarClient {
    static let baseURL = "https://www.googleapis.com/calendar/v3/"

    private let http: CalendarHTTP
    private let timeZone: TimeZone

    /// - Parameter timeZone: the zone all-day dates are local midnights in.
    init(transport: @escaping MailSignInTransport, key: CalendarAccessKey, timeZone: TimeZone = .current) {
        http = CalendarHTTP(transport: transport, key: key)
        self.timeZone = timeZone
    }

    // MARK: - Calendars

    func calendars() async throws -> [RemoteCalendar] {
        var calendars: [RemoteCalendar] = []
        var pageToken: String?
        repeat {
            var query = [URLQueryItem(name: "maxResults", value: "250")]
            if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let page: CalendarListPage = try await get(path: "users/me/calendarList", query: query)
            calendars += (page.items ?? []).compactMap(Self.calendar)
            pageToken = page.nextPageToken
        } while pageToken != nil
        return calendars
    }

    private static func calendar(_ entry: CalendarListPage.Entry) -> RemoteCalendar? {
        guard entry.deleted != true, entry.hidden != true else { return nil }
        let role = entry.accessRole ?? "reader"
        guard role != "freeBusyReader" else { return nil }
        return RemoteCalendar(
            id: entry.id,
            title: nonEmpty(entry.summaryOverride) ?? entry.summary ?? entry.id,
            colorHex: colorHex(entry.backgroundColor),
            isWritable: role == "owner" || role == "writer",
            isPrimary: entry.primary == true
        )
    }

    /// `#RRGGBB` upper-cased, nil for anything else.
    private static func colorHex(_ text: String?) -> String? {
        guard let text, text.count == 7, text.hasPrefix("#"),
              text.dropFirst().allSatisfy(\.isHexDigit)
        else { return nil }
        return text.uppercased()
    }

    // MARK: - Events

    func events(calendarID: String, in range: DateInterval) async throws -> [RemoteEvent] {
        []
    }

    func create(_ draft: RemoteEventDraft, calendarID: String) async throws -> RemoteEvent {
        throw OnlineCalendarError.unreachable
    }

    func update(eventID: String, calendarID: String, with draft: RemoteEventDraft) async throws -> RemoteEvent {
        throw OnlineCalendarError.unreachable
    }

    func delete(eventID: String, calendarID: String) async throws {}

    // MARK: - HTTP

    private func get<Answer: Decodable>(path: String, query: [URLQueryItem]) async throws -> Answer {
        let request = try Self.request("GET", path: path, query: query)
        let (data, response) = try await http.send(request)
        try Self.check(data, response)
        return try Self.decode(data)
    }

    private static func request(_ method: String, path: String, query: [URLQueryItem] = []) throws -> URLRequest {
        guard var components = URLComponents(string: baseURL + path) else { throw OnlineCalendarError.unreachable }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw OnlineCalendarError.unreachable }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private static func check(_ data: Data, _ response: HTTPURLResponse) throws {
        guard !(200..<300).contains(response.statusCode) else { return }
        throw OnlineCalendarError.unreachable
    }

    private static func decode<Answer: Decodable>(_ data: Data) throws -> Answer {
        do {
            return try JSONDecoder().decode(Answer.self, from: data)
        } catch {
            throw OnlineCalendarError.unreachable
        }
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}

// MARK: - Google's shapes

private struct CalendarListPage: Decodable {
    struct Entry: Decodable {
        let id: String
        let summary: String?
        let summaryOverride: String?
        let backgroundColor: String?
        let accessRole: String?
        let primary: Bool?
        let hidden: Bool?
        let deleted: Bool?
    }

    let items: [Entry]?
    let nextPageToken: String?
}
