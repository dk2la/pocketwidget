import Foundation

/// A Microsoft account's calendars over Microsoft Graph v1.0, for personal
/// and work or school accounts alike (everything goes through `/me`).
///
/// Checked against learn.microsoft.com on 2026-11-30:
/// - Paging (graph/paging): a page that has more carries `@odata.nextLink`;
///   "use the entire URL … in a GET request", until no link comes back.
///   Custom headers such as `Prefer` are sent again on every page.
/// - Calendar view (graph/api/calendar-list-calendarview): occurrences,
///   exceptions and single instances in the range, recurring series
///   expanded; `startDateTime` / `endDateTime` are ISO 8601 and "aren't
///   impacted by" the `Prefer: outlook.timezone` header; `$top` is 1…1000.
/// - Time zones (graph/api/event-get): `Prefer: outlook.timezone` sets the
///   zone of `start` / `end` in the answer, UTC when absent;
///   `Prefer: outlook.body-content-type="text"` returns `body` as text
///   instead of HTML.
/// - Writable zones (graph/api/resources/datetimetimezone): Windows zone
///   names plus a fixed list of IANA names; create and update "might not
///   support all", so a zone outside that list is written as UTC.
struct MicrosoftCalendarClient: OnlineCalendarClient {
    private let http: CalendarHTTP
    private let timeZone: TimeZone

    private static let base = URL(string: "https://graph.microsoft.com/v1.0")!

    /// - Parameter timeZone: where all-day events' days begin.
    init(transport: @escaping MailSignInTransport, key: CalendarAccessKey, timeZone: TimeZone = .current) {
        http = CalendarHTTP(transport: transport, key: key)
        self.timeZone = timeZone
    }

    // MARK: - Calendars

    /// `GET /me/calendars`, every page (graph/api/user-list-calendars).
    func calendars() async throws -> [RemoteCalendar] {
        let url = Self.url(path: ["me", "calendars"], query: [
            URLQueryItem(name: "$select", value: "id,name,color,hexColor,canEdit,isDefaultCalendar"),
        ])
        let pages: [GraphCalendar] = try await allPages(from: url)
        return pages.map { calendar in
            RemoteCalendar(
                id: calendar.id,
                title: calendar.name ?? "",
                colorHex: Self.colorHex(hex: calendar.hexColor, theme: calendar.color),
                isWritable: calendar.canEdit ?? false,
                isPrimary: calendar.isDefaultCalendar ?? false
            )
        }
    }

    /// `hexColor` is empty until the person picks a colour; the `color`
    /// theme stands in then. Graph documents the theme names only, so these
    /// are close to what Outlook on the web shows.
    private static func colorHex(hex: String?, theme: String?) -> String? {
        if let hex, hex.count == 7, hex.hasPrefix("#"), UInt32(hex.dropFirst(), radix: 16) != nil {
            return hex.uppercased()
        }
        return switch theme {
        case "lightBlue": "#6CA6E0"
        case "lightGreen": "#87D28E"
        case "lightOrange": "#F7A35C"
        case "lightGray": "#A0A0A0"
        case "lightYellow": "#F2D45C"
        case "lightTeal": "#5CC7C0"
        case "lightPink": "#F08CC0"
        case "lightBrown": "#C09872"
        case "lightRed": "#F07878"
        default: nil
        }
    }

    // MARK: - Events

    /// `GET /me/calendars/{id}/calendarView`, every page. Times come back in
    /// UTC (see `prefer`), so a timed event never depends on Windows zone
    /// names; cancelled occurrences are left out.
    func events(calendarID: String, in range: DateInterval) async throws -> [RemoteEvent] {
        let stamp = ISO8601DateFormatter()
        let url = Self.url(path: ["me", "calendars", calendarID, "calendarView"], query: [
            URLQueryItem(name: "startDateTime", value: stamp.string(from: range.start)),
            URLQueryItem(name: "endDateTime", value: stamp.string(from: range.end)),
            URLQueryItem(name: "$select", value: Self.eventFields),
            URLQueryItem(name: "$top", value: "250"),
        ])
        let items: [GraphEvent] = try await allPages(from: url)
        return items
            .filter { $0.isCancelled != true }
            .compactMap { remoteEvent($0, calendarID: calendarID) }
    }

    private static let eventFields = [
        "id", "subject", "start", "end", "isAllDay", "isCancelled", "isOrganizer", "location", "body",
        "attendees", "organizer", "onlineMeeting", "onlineMeetingUrl", "webLink",
    ].joined(separator: ",")

    /// - Parameter fallback: the times to keep when Graph answers in a zone
    ///   Foundation does not know (a Windows zone name on a write).
    private func remoteEvent(_ event: GraphEvent, calendarID: String, fallback: (start: Date, end: Date)? = nil) -> RemoteEvent? {
        let isAllDay = event.isAllDay ?? false
        let times: (start: Date, end: Date)
        if let start = date(event.start, isAllDay: isAllDay), let end = date(event.end, isAllDay: isAllDay) {
            times = (start, end)
        } else if let fallback {
            times = fallback
        } else {
            return nil
        }
        let location = Self.nonEmpty(event.location?.displayName)
        let notes = Self.nonEmpty(event.body?.content)
        let joinURL = Self.webURL(event.onlineMeeting?.joinUrl)
            ?? Self.webURL(event.onlineMeetingUrl)
            ?? Self.firstLink(in: location)
            ?? Self.firstLink(in: notes)
        let isOwn = event.isOrganizer ?? true
        return RemoteEvent(
            id: event.id,
            calendarID: calendarID,
            title: event.subject ?? "",
            start: times.start,
            end: times.end,
            isAllDay: isAllDay,
            location: location,
            notes: notes,
            url: nil,
            joinURL: joinURL,
            attendees: Self.attendees(of: event, isOwn: isOwn),
            isOwn: isOwn,
            pageURL: event.webLink.flatMap(URL.init(string:))
        )
    }

    /// A timed value is read in its own zone (UTC, as asked). An all-day
    /// value is midnight in whatever zone was asked for, so only its date
    /// counts: it becomes midnight of that day here.
    private func date(_ value: GraphDateTime?, isAllDay: Bool) -> Date? {
        guard let value, var parts = Self.components(value.dateTime) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        if isAllDay {
            calendar.timeZone = timeZone
            parts.hour = 0
            parts.minute = 0
            parts.second = 0
        } else {
            guard let zone = Self.zone(value.timeZone) else { return nil }
            calendar.timeZone = zone
        }
        return calendar.date(from: parts)
    }

    /// `2026-12-02T09:00:00.0000000` → its fields; fractions are dropped.
    private static func components(_ text: String) -> DateComponents? {
        let fields = text.prefix(19).split(whereSeparator: { "-T:".contains($0) }).compactMap { Int($0) }
        guard fields.count == 6 else { return nil }
        return DateComponents(year: fields[0], month: fields[1], day: fields[2], hour: fields[3], minute: fields[4], second: fields[5])
    }

    private static func zone(_ name: String?) -> TimeZone? {
        guard let name, !name.isEmpty else { return TimeZone(identifier: "UTC") }
        if name.caseInsensitiveCompare("UTC") == .orderedSame || name == "tzone://Microsoft/Utc" {
            return TimeZone(identifier: "UTC")
        }
        return TimeZone(identifier: name)
    }

    /// Graph lists attendees without the organizer; the row shows the
    /// organizer too, first, when the event has guests at all.
    private static func attendees(of event: GraphEvent, isOwn: Bool) -> [CalendarEvent.Attendee] {
        let organizerEmail = event.organizer?.emailAddress?.address?.lowercased()
        var list = (event.attendees ?? []).map { attendee in
            let email = nonEmpty(attendee.emailAddress?.address)
            let isOrganizer = email != nil && email?.lowercased() == organizerEmail
            return CalendarEvent.Attendee(
                name: attendee.emailAddress?.name ?? "",
                email: email,
                status: isOrganizer ? .accepted : status(attendee.status?.response),
                isOrganizer: isOrganizer,
                isCurrentUser: isOrganizer && isOwn
            )
        }
        if !list.isEmpty, !list.contains(where: \.isOrganizer), let organizer = event.organizer?.emailAddress {
            list.insert(CalendarEvent.Attendee(
                name: organizer.name ?? "",
                email: nonEmpty(organizer.address),
                status: .accepted,
                isOrganizer: true,
                isCurrentUser: isOwn
            ), at: 0)
        }
        return list
    }

    private static func status(_ response: String?) -> CalendarEvent.Attendee.Status {
        switch response {
        case "accepted", "organizer": .accepted
        case "declined": .declined
        case "tentativelyAccepted": .tentative
        case "none", "notResponded": .pending
        default: .unknown
        }
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private static func webURL(_ text: String?) -> URL? {
        guard let text = nonEmpty(text), let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http"
        else { return nil }
        return url
    }

    /// The first web link in free text: a Zoom or Meet link pasted into the
    /// location or the description.
    private static func firstLink(in text: String?) -> URL? {
        guard let text, let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        else { return nil }
        let matches = detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
        return matches.lazy.compactMap { webURL($0.url?.absoluteString) }.first
    }

    // MARK: - Writes

    /// `POST /me/calendars/{id}/events` (graph/api/calendar-post-events).
    func create(_ draft: RemoteEventDraft, calendarID: String) async throws -> RemoteEvent {
        let url = Self.url(path: ["me", "calendars", calendarID, "events"])
        return try await write(draft, to: request(url, method: "POST", body: body(of: draft)), calendarID: calendarID)
    }

    /// `PATCH /me/events/{id}` (graph/api/event-update). A calendar view
    /// hands out occurrence ids, so this edits that occurrence only.
    func update(eventID: String, calendarID: String, with draft: RemoteEventDraft) async throws -> RemoteEvent {
        let url = Self.url(path: ["me", "events", eventID])
        return try await write(draft, to: request(url, method: "PATCH", body: body(of: draft)), calendarID: calendarID)
    }

    /// `DELETE /me/events/{id}` (graph/api/event-delete): an occurrence id
    /// cancels that occurrence only.
    func delete(eventID: String, calendarID: String) async throws {
        _ = try await send(request(Self.url(path: ["me", "events", eventID]), method: "DELETE"))
    }

    private func write(_ draft: RemoteEventDraft, to request: URLRequest, calendarID: String) async throws -> RemoteEvent {
        let event: GraphEvent = try decoded(await send(request))
        let end = draft.isAllDay ? Self.dayAfter(draft.end, in: localZone(draft)) : draft.end
        guard let written = remoteEvent(event, calendarID: calendarID, fallback: (draft.start, end)) else {
            throw OnlineCalendarError.unreachable
        }
        return written
    }

    /// Times go as wall-clock values in the draft's zone when Graph takes
    /// that zone, else in UTC. An all-day event runs from midnight of its
    /// first day to midnight after its last (`isAllDay` wants midnights in
    /// one zone). Emptied fields are sent empty so an edit clears them.
    private func body(of draft: RemoteEventDraft) -> Data? {
        let (zone, zoneName) = Self.writeZone(draft)
        let start: String
        let end: String
        if draft.isAllDay {
            // The days are the draft's own; their midnights are labelled
            // with the written zone.
            let local = localZone(draft)
            start = Self.wallClock(draft.start, in: local, midnight: true)
            end = Self.wallClock(Self.dayAfter(draft.end, in: local), in: local, midnight: true)
        } else {
            start = Self.wallClock(draft.start, in: zone, midnight: false)
            end = Self.wallClock(draft.end, in: zone, midnight: false)
        }
        let object: [String: Any] = [
            "subject": draft.title,
            "isAllDay": draft.isAllDay,
            "start": ["dateTime": start, "timeZone": zoneName],
            "end": ["dateTime": end, "timeZone": zoneName],
            "location": ["displayName": draft.location ?? ""],
            "body": ["contentType": "text", "content": draft.notes ?? ""],
        ]
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    /// The zone to write in and Graph's name for it (Foundation calls UTC
    /// "GMT").
    private static func writeZone(_ draft: RemoteEventDraft) -> (zone: TimeZone, name: String) {
        if writableZones.contains(draft.timeZone), let zone = TimeZone(identifier: draft.timeZone) {
            return (zone, draft.timeZone)
        }
        return (TimeZone(identifier: "UTC")!, "UTC")
    }

    /// The zone the draft's all-day midnights are in.
    private func localZone(_ draft: RemoteEventDraft) -> TimeZone {
        TimeZone(identifier: draft.timeZone) ?? timeZone
    }

    private static func dayAfter(_ date: Date, in zone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date
    }

    /// `2026-12-02T10:00:00` in `zone`, or that day's midnight.
    private static func wallClock(_ date: Date, in zone: TimeZone, midnight: Bool) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let day = midnight ? calendar.startOfDay(for: date) : date
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: day)
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0
        )
    }

    /// The IANA names Graph lists beside Windows zone names
    /// (graph/api/resources/datetimetimezone, "Additional time zones").
    private static let writableZones: Set<String> = [
        "UTC", "Etc/GMT+12", "Etc/GMT+11", "Pacific/Honolulu", "America/Anchorage", "America/Santa_Isabel",
        "America/Los_Angeles", "America/Phoenix", "America/Chihuahua", "America/Denver", "America/Guatemala",
        "America/Chicago", "America/Mexico_City", "America/Regina", "America/Bogota", "America/New_York",
        "America/Indiana/Indianapolis", "America/Caracas", "America/Asuncion", "America/Halifax", "America/Cuiaba",
        "America/La_Paz", "America/Santiago", "America/St_Johns", "America/Sao_Paulo",
        "America/Argentina/Buenos_Aires", "America/Cayenne", "America/Godthab", "America/Montevideo",
        "America/Bahia", "Etc/GMT+2", "Atlantic/Azores", "Atlantic/Cape_Verde", "Africa/Casablanca", "Etc/GMT",
        "Europe/London", "Atlantic/Reykjavik", "Europe/Berlin", "Europe/Budapest", "Europe/Paris", "Europe/Warsaw",
        "Africa/Lagos", "Africa/Windhoek", "Europe/Bucharest", "Asia/Beirut", "Africa/Cairo", "Asia/Damascus",
        "Africa/Johannesburg", "Europe/Kyiv", "Europe/Istanbul", "Asia/Jerusalem", "Asia/Amman", "Asia/Baghdad",
        "Europe/Kaliningrad", "Asia/Riyadh", "Africa/Nairobi", "Asia/Tehran", "Asia/Dubai", "Asia/Baku",
        "Europe/Moscow", "Indian/Mauritius", "Asia/Tbilisi", "Asia/Yerevan", "Asia/Kabul", "Asia/Karachi",
        "Asia/Tashkent", "Asia/Kolkata", "Asia/Colombo", "Asia/Kathmandu", "Asia/Almaty", "Asia/Dhaka",
        "Asia/Yekaterinburg", "Asia/Rangoon", "Asia/Yangon", "Asia/Bangkok", "Asia/Novosibirsk", "Asia/Shanghai",
        "Asia/Krasnoyarsk", "Asia/Singapore", "Australia/Perth", "Asia/Taipei", "Asia/Ulaanbaatar", "Asia/Irkutsk",
        "Asia/Tokyo", "Asia/Seoul", "Australia/Adelaide", "Australia/Darwin", "Australia/Brisbane",
        "Australia/Sydney", "Pacific/Port_Moresby", "Australia/Hobart", "Asia/Yakutsk", "Pacific/Guadalcanal",
        "Asia/Vladivostok", "Pacific/Auckland", "Etc/GMT-12", "Pacific/Fiji", "Asia/Magadan", "Pacific/Tongatapu",
        "Pacific/Apia", "Pacific/Kiritimati",
    ]

    // MARK: - HTTP

    /// Follows `@odata.nextLink` until the last page.
    private func allPages<Item: Decodable>(from first: URL) async throws -> [Item] {
        var items: [Item] = []
        var next: URL? = first
        while let url = next {
            let page: GraphPage<Item> = try await decoded(send(request(url)))
            items += page.value
            next = page.nextLink.flatMap(URL.init(string:))
        }
        return items
    }

    /// Asked on every request, every page and every write: times in UTC,
    /// bodies as text.
    private static let prefer = #"outlook.timezone="UTC", outlook.body-content-type="text""#

    private func request(_ url: URL, method: String = "GET", body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.prefer, forHTTPHeaderField: "Prefer")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    /// Sends and sorts the answer: 2xx is data; 400 and 403 carry Graph's
    /// own reason; 404 is gone; anything else proves nothing.
    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await http.send(request)
        switch response.statusCode {
        case 200 ..< 300:
            return data
        case 404, 410:
            throw OnlineCalendarError.notFound
        case 400, 403:
            guard let reason = (try? JSONDecoder().decode(GraphErrorBody.self, from: data))?.error.message,
                  !reason.isEmpty
            else { throw OnlineCalendarError.unreachable }
            throw OnlineCalendarError.rejected(reason)
        default:
            throw OnlineCalendarError.unreachable
        }
    }

    private func decoded<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw OnlineCalendarError.unreachable
        }
    }

    /// Path segments are percent-encoded one by one: Graph ids carry `/`,
    /// `+` and `=`.
    private static func url(path: [String], query: [URLQueryItem] = []) -> URL {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/+=?#")
        let encoded = path.map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0 }
        var components = URLComponents(string: base.absoluteString + "/" + encoded.joined(separator: "/"))!
        if !query.isEmpty { components.queryItems = query }
        return components.url!
    }
}

// MARK: - Graph JSON

private struct GraphPage<Item: Decodable>: Decodable {
    let value: [Item]
    let nextLink: String?

    enum CodingKeys: String, CodingKey {
        case value
        case nextLink = "@odata.nextLink"
    }
}

private struct GraphErrorBody: Decodable {
    struct Detail: Decodable { let message: String? }
    let error: Detail
}

private struct GraphDateTime: Decodable {
    let dateTime: String
    let timeZone: String?
}

private struct GraphEmailAddress: Decodable {
    let name: String?
    let address: String?
}

private struct GraphEvent: Decodable {
    struct Location: Decodable { let displayName: String? }
    struct Body: Decodable { let content: String? }
    struct OnlineMeeting: Decodable { let joinUrl: String? }
    struct Recipient: Decodable { let emailAddress: GraphEmailAddress? }
    struct Status: Decodable { let response: String? }
    struct Attendee: Decodable {
        let emailAddress: GraphEmailAddress?
        let status: Status?
    }

    let id: String
    let subject: String?
    let start: GraphDateTime?
    let end: GraphDateTime?
    let isAllDay: Bool?
    let isCancelled: Bool?
    let isOrganizer: Bool?
    let location: Location?
    let body: Body?
    let attendees: [Attendee]?
    let organizer: Recipient?
    let onlineMeeting: OnlineMeeting?
    let onlineMeetingUrl: String?
    let webLink: String?
}

private struct GraphCalendar: Decodable {
    let id: String
    let name: String?
    let color: String?
    let hexColor: String?
    let canEdit: Bool?
    let isDefaultCalendar: Bool?
}
