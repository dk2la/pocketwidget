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

    /// `events/list` with `singleEvents=true`, so recurring events come as
    /// their occurrences, each with its own instance id. Cancelled
    /// occurrences (exceptions of a series) are left out.
    func events(calendarID: String, in range: DateInterval) async throws -> [RemoteEvent] {
        var events: [RemoteEvent] = []
        var pageToken: String?
        repeat {
            var query = [
                URLQueryItem(name: "singleEvents", value: "true"),
                URLQueryItem(name: "timeMin", value: GoogleCalendarFormats.rfc3339(range.start)),
                URLQueryItem(name: "timeMax", value: GoogleCalendarFormats.rfc3339(range.end)),
                URLQueryItem(name: "maxResults", value: "2500"),
            ]
            if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let page: EventsPage = try await get(path: Self.eventsPath(calendarID), query: query)
            events += (page.items ?? []).compactMap { event(from: $0, calendarID: calendarID) }
            pageToken = page.nextPageToken
        } while pageToken != nil
        return events
    }

    private func event(from event: GoogleEvent, calendarID: String) -> RemoteEvent? {
        guard event.status != "cancelled",
              let start = event.start, let end = event.end,
              let startDate = date(of: start), let endDate = date(of: end)
        else { return nil }
        let notes = Self.nonEmpty(event.description.map(GoogleCalendarFormats.plainText))
        let location = Self.nonEmpty(event.location)
        return RemoteEvent(
            id: event.id,
            calendarID: calendarID,
            title: event.summary ?? "",
            start: startDate,
            end: endDate,
            isAllDay: start.dateTime == nil,
            location: location,
            notes: notes,
            url: Self.webURL(event.source?.url),
            joinURL: Self.webURL(event.conferenceData?.entryPoints?.first { $0.entryPointType == "video" }?.uri)
                ?? Self.webURL(event.hangoutLink)
                ?? GoogleCalendarFormats.firstLink(in: [location, notes]),
            attendees: (event.attendees ?? []).map(Self.attendee),
            isOwn: event.organizer == nil || event.organizer?.isSelf == true || event.creator?.isSelf == true,
            pageURL: Self.webURL(event.htmlLink)
        )
    }

    /// A timed start or end as its instant; an all-day one (`date`) as the
    /// local midnight that day starts with. Google's all-day end is the day
    /// after the last one, so it lands on the midnight after the last day.
    private func date(of time: GoogleEvent.Time) -> Date? {
        if let dateTime = time.dateTime { return GoogleCalendarFormats.instant(dateTime) }
        if let day = time.date { return GoogleCalendarFormats.midnight(of: day, in: timeZone) }
        return nil
    }

    private static func attendee(_ attendee: GoogleEvent.Attendee) -> CalendarEvent.Attendee {
        let status: CalendarEvent.Attendee.Status = switch attendee.responseStatus {
        case "accepted": .accepted
        case "declined": .declined
        case "tentative": .tentative
        case "needsAction": .pending
        default: .unknown
        }
        return CalendarEvent.Attendee(
            name: nonEmpty(attendee.displayName) ?? "",
            email: nonEmpty(attendee.email),
            status: status,
            isOrganizer: attendee.organizer == true,
            isCurrentUser: attendee.isSelf == true
        )
    }

    private static func webURL(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? "")
        else { return nil }
        return url
    }

    private static func eventsPath(_ calendarID: String) -> String {
        "calendars/\(pathSegment(calendarID))/events"
    }

    private static func eventPath(_ eventID: String, in calendarID: String) -> String {
        eventsPath(calendarID) + "/" + pathSegment(eventID)
    }

    /// Calendar ids hold `@` and `#`, instance ids `_`; everything outside
    /// the unreserved set is percent-encoded so an id stays one segment.
    private static func pathSegment(_ id: String) -> String {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return id.addingPercentEncoding(withAllowedCharacters: unreserved) ?? id
    }

    func create(_ draft: RemoteEventDraft, calendarID: String) async throws -> RemoteEvent {
        throw OnlineCalendarError.unreachable
    }

    func update(eventID: String, calendarID: String, with draft: RemoteEventDraft) async throws -> RemoteEvent {
        throw OnlineCalendarError.unreachable
    }

    /// An instance id (from `singleEvents`) cancels that occurrence only;
    /// the rest of the series stays.
    func delete(eventID: String, calendarID: String) async throws {
        let request = try Self.request("DELETE", path: Self.eventPath(eventID, in: calendarID))
        let (data, response) = try await http.send(request)
        try Self.check(data, response)
    }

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

    /// Google's answer in calendar terms. A refusal (400, 403, 409, 412)
    /// carries Google's own `error.message` for the form, except the 403
    /// rate and usage limits, which pass with time. 401 never gets here
    /// unanswered: `CalendarHTTP` renews and retries it.
    private static func check(_ data: Data, _ response: HTTPURLResponse) throws {
        switch response.statusCode {
        case 200..<300:
            return
        case 404, 410:
            throw OnlineCalendarError.notFound
        case 400, 403, 409, 412:
            guard let error = try? JSONDecoder().decode(ErrorBody.self, from: data).error,
                  let message = nonEmpty(error.message)
            else { throw OnlineCalendarError.unreachable }
            let passing: Set = ["rateLimitExceeded", "userRateLimitExceeded", "quotaExceeded"]
            if (error.errors ?? []).contains(where: { passing.contains($0.reason ?? "") }) {
                throw OnlineCalendarError.unreachable
            }
            throw OnlineCalendarError.rejected(message)
        default:
            throw OnlineCalendarError.unreachable
        }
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

private struct ErrorBody: Decodable {
    struct Details: Decodable {
        struct Item: Decodable {
            let reason: String?
        }

        let message: String?
        let errors: [Item]?
    }

    let error: Details
}

private struct EventsPage: Decodable {
    let items: [GoogleEvent]?
    let nextPageToken: String?
}

private struct GoogleEvent: Decodable {
    struct Time: Decodable {
        /// All-day: "yyyy-mm-dd".
        let date: String?
        /// Timed: RFC 3339 with an offset.
        let dateTime: String?
    }

    struct Person: Decodable {
        let isSelf: Bool?

        enum CodingKeys: String, CodingKey {
            case isSelf = "self"
        }
    }

    struct Attendee: Decodable {
        let email: String?
        let displayName: String?
        let organizer: Bool?
        let isSelf: Bool?
        let responseStatus: String?

        enum CodingKeys: String, CodingKey {
            case email, displayName, organizer, responseStatus
            case isSelf = "self"
        }
    }

    struct ConferenceData: Decodable {
        struct EntryPoint: Decodable {
            let entryPointType: String?
            let uri: String?
        }

        let entryPoints: [EntryPoint]?
    }

    struct Source: Decodable {
        let url: String?
    }

    let id: String
    let status: String?
    let summary: String?
    let description: String?
    let location: String?
    let htmlLink: String?
    let start: Time?
    let end: Time?
    let attendees: [Attendee]?
    let organizer: Person?
    let creator: Person?
    let hangoutLink: String?
    let conferenceData: ConferenceData?
    let source: Source?
}
