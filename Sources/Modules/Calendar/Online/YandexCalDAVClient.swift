import Foundation

/// Yandex Calendar over CalDAV at `caldav.yandex.ru`, with the Yandex ID
/// OAuth key sent as `Authorization: OAuth <key>` (permission
/// `calendar:all`; see docs/yandex-caldav-oauth.md).
///
/// - Calendars: found from `current-user-principal` → `calendar-home-set` →
///   the home's VEVENT collections. The primary one is `events-default`
///   when present (Yandex's default calendar), else the first writable.
/// - Events: a calendar-query with `<C:expand>`, so the server returns each
///   occurrence with its RECURRENCE-ID. A server that ignores the
///   expansion still gives correct single events; a recurring series then
///   shows only as its first occurrence (no local RRULE evaluation).
/// - Event ids are opaque: the resource href, plus `#` and the occurrence's
///   recurrence id (UTC `…Z` or a `yyyyMMdd` date) for an occurrence, so
///   edit and delete touch that occurrence only.
/// - Yandex has no stable web address for one event, so `pageURL` is nil.
struct YandexCalDAVClient: OnlineCalendarClient {
    static let server = URL(string: "https://caldav.yandex.ru/")!

    private let http: CalendarHTTP
    private let accountEmail: String
    private let timeZone: TimeZone

    init(transport: @escaping MailSignInTransport, key: CalendarAccessKey, accountEmail: String, timeZone: TimeZone = .current) {
        http = CalendarHTTP(transport: transport, key: key, scheme: "OAuth")
        self.accountEmail = accountEmail
        self.timeZone = timeZone
    }

    // MARK: - Calendars

    func calendars() async throws -> [RemoteCalendar] {
        let root = try await propfind(Self.server, depth: "0", body: CalDAVXML.principalQuery)
        let principal = root.first?[.dav("current-user-principal")]?.hrefs.first
        var home: String?
        if let principal {
            let found = try await propfind(url(principal), depth: "0", body: CalDAVXML.homeSetQuery)
            home = found.first?[.caldav("calendar-home-set")]?.hrefs.first
        }
        let homeURL = try url(home ?? "/calendars/\(accountEmail)/")
        let listing = try await propfind(homeURL, depth: "1", body: CalDAVXML.calendarsQuery)
        let calendars = listing.compactMap(Self.calendar)
        let primary = calendars.first { $0.id.hasSuffix("/events-default/") } ?? calendars.first { $0.isWritable } ?? calendars.first
        return calendars.map { calendar in
            RemoteCalendar(
                id: calendar.id,
                title: calendar.title,
                colorHex: calendar.colorHex,
                isWritable: calendar.isWritable,
                isPrimary: calendar.id == primary?.id
            )
        }
    }

    private static func calendar(from response: DAVResponse) -> RemoteCalendar? {
        guard response[.dav("resourcetype")]?.children.contains(.caldav("calendar")) == true else { return nil }
        if let components = response[.caldav("supported-calendar-component-set")]?.componentNames,
           !components.contains("VEVENT") {
            return nil
        }
        let isWritable = response[.dav("current-user-privilege-set")].map { privileges in
            !privileges.children.isDisjoint(with: [.dav("write"), .dav("write-content"), .dav("all")])
        } ?? true
        let title = response[.dav("displayname")]?.text ?? ""
        return RemoteCalendar(
            id: response.href,
            title: title.isEmpty ? response.href : title,
            colorHex: response[.apple("calendar-color")].flatMap { color(from: $0.text) },
            isWritable: isWritable,
            isPrimary: false
        )
    }

    /// `#RRGGBB` from `#RRGGBB` or `#RRGGBBAA`, upper-cased.
    private static func color(from text: String) -> String? {
        let hex = text.trimmingCharacters(in: .whitespaces).uppercased()
        guard hex.hasPrefix("#"), hex.count == 7 || hex.count == 9,
              hex.dropFirst().allSatisfy(\.isHexDigit) else { return nil }
        return String(hex.prefix(7))
    }

    // MARK: - Events

    func events(calendarID: String, in range: DateInterval) async throws -> [RemoteEvent] {
        var request = URLRequest(url: try url(calendarID))
        request.httpMethod = "REPORT"
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(CalDAVXML.eventsQuery(in: range).utf8)
        let (data, response) = try await http.send(request)
        try check(response, data)
        guard let responses = CalDAVXML.responses(in: data) else { throw OnlineCalendarError.unreachable }
        var events: [RemoteEvent] = []
        for resource in responses {
            guard let ics = resource[.caldav("calendar-data")]?.text, !ics.isEmpty else { continue }
            for vevent in Self.vevents(in: ics) {
                guard let event = event(from: vevent, href: resource.href, calendarID: calendarID),
                      event.end > range.start || (event.end == event.start && event.start >= range.start),
                      event.start < range.end
                else { continue }
                events.append(event)
            }
        }
        return events.sorted { $0.start < $1.start }
    }

    private func event(from vevent: ICalComponent, href: String, calendarID: String) -> RemoteEvent? {
        guard let times = times(of: vevent) else { return nil }
        let occurrence: String? = if let recurrence = vevent.first("RECURRENCE-ID") {
            recurrence.dateValue(floatingIn: timeZone).map { pack($0) }
        } else if vevent.first("RRULE") != nil {
            // Not expanded by the server: the series' first occurrence.
            vevent.first("DTSTART")?.dateValue(floatingIn: timeZone).map { pack($0) }
        } else {
            nil
        }
        let organizer = vevent.first("ORGANIZER").flatMap { Self.email(from: $0.value) }
        let notes = vevent.first("DESCRIPTION")?.text.nilIfEmpty
        let location = vevent.first("LOCATION")?.text.nilIfEmpty
        let url = vevent.first("URL").flatMap { URL(string: $0.value.trimmingCharacters(in: .whitespaces)) }
        let joinURL = url.flatMap { $0.scheme?.lowercased().hasPrefix("http") == true ? $0 : nil }
            ?? Self.firstLink(in: location) ?? Self.firstLink(in: notes)
        return RemoteEvent(
            id: occurrence.map { href + "#" + $0 } ?? href,
            calendarID: calendarID,
            title: vevent.first("SUMMARY")?.text ?? "",
            start: times.start,
            end: times.end,
            isAllDay: times.isAllDay,
            location: location,
            notes: notes,
            url: url,
            joinURL: joinURL,
            attendees: vevent.all("ATTENDEE").map { attendee(from: $0, organizer: organizer) },
            isOwn: organizer.map { isAccount($0) } ?? true,
            pageURL: nil
        )
    }

    /// Start, end (exclusive midnight for all-day), and whether it is
    /// all-day. No DTEND or DURATION: a day for an all-day event, an
    /// instant otherwise (RFC 5545 §3.6.1).
    private func times(of vevent: ICalComponent) -> (start: Date, end: Date, isAllDay: Bool)? {
        guard let start = vevent.first("DTSTART")?.dateValue(floatingIn: timeZone) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var end = start.isDate ? calendar.date(byAdding: .day, value: 1, to: start.date) ?? start.date : start.date
        if let dtend = vevent.first("DTEND")?.dateValue(floatingIn: timeZone) {
            end = dtend.date
        } else if let duration = vevent.first("DURATION").flatMap({ ICalendar.duration($0.value) }) {
            end = calendar.date(byAdding: duration, to: start.date) ?? start.date
        }
        return (start.date, max(end, start.date), start.isDate)
    }

    private func attendee(from property: ICalProperty, organizer: String?) -> CalendarEvent.Attendee {
        let email = Self.email(from: property.value)
        let status: CalendarEvent.Attendee.Status = switch property.parameters["PARTSTAT"]?.uppercased() {
        case "ACCEPTED": .accepted
        case "DECLINED": .declined
        case "TENTATIVE": .tentative
        case "NEEDS-ACTION", nil: .pending
        default: .unknown
        }
        return CalendarEvent.Attendee(
            name: property.parameters["CN"] ?? "",
            email: email,
            status: status,
            isOrganizer: email != nil && email?.lowercased() == organizer?.lowercased(),
            isCurrentUser: email.map { isAccount($0) } ?? false
        )
    }

    private func isAccount(_ email: String) -> Bool {
        email.caseInsensitiveCompare(accountEmail) == .orderedSame
    }

    private static func email(from value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard trimmed.lowercased().hasPrefix("mailto:") else { return trimmed.contains("@") ? trimmed : nil }
        return String(trimmed.dropFirst(7)).nilIfEmpty
    }

    private static func firstLink(in text: String?) -> URL? {
        guard let text, let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let match = detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).first {
            $0.url?.scheme?.lowercased().hasPrefix("http") == true
        }
        return match?.url
    }

    private static func vevents(in ics: String) -> [ICalComponent] {
        ICalendar.parse(ics).flatMap { root in
            root.name == "VEVENT" ? [root] : root.components.filter { $0.name == "VEVENT" }
        }
    }

    // MARK: - Writing

    func create(_ draft: RemoteEventDraft, calendarID: String) async throws -> RemoteEvent {
        let uid = UUID().uuidString
        let collection = calendarID.hasSuffix("/") ? calendarID : calendarID + "/"
        let href = collection + uid + ".ics"
        var vevent = ICalComponent(name: "VEVENT", properties: [ICalProperty(name: "UID", value: uid)])
        apply(draft, to: &vevent)
        let calendar = ICalComponent(
            name: "VCALENDAR",
            properties: [
                ICalProperty(name: "VERSION", value: "2.0"),
                ICalProperty(name: "PRODID", value: "-//Pocket//Calendar//EN"),
            ],
            components: [vevent]
        )
        try await put(calendar, at: href, headers: ["If-None-Match": "*"])
        return try mapped(vevent, href: href, calendarID: calendarID)
    }

    func update(eventID: String, calendarID: String, with draft: RemoteEventDraft) async throws -> RemoteEvent {
        let (href, occurrence) = unpack(eventID)
        var (calendar, etag) = try await resource(href)
        guard let seriesIndex = calendar.components.firstIndex(where: { $0.name == "VEVENT" && $0.first("RECURRENCE-ID") == nil })
            ?? calendar.components.firstIndex(where: { $0.name == "VEVENT" })
        else { throw OnlineCalendarError.notFound }
        let changed: ICalComponent
        if let occurrence {
            let series = calendar.components[seriesIndex]
            var override: ICalComponent
            if let index = overrideIndex(in: calendar, for: occurrence) {
                override = calendar.components.remove(at: index)
            } else {
                override = series
                for name in ["RRULE", "RDATE", "EXDATE", "EXRULE"] { override.set(name, nil) }
                override.set("RECURRENCE-ID", occurrenceProperty("RECURRENCE-ID", occurrence, like: series))
            }
            apply(draft, to: &override)
            calendar.components.append(override)
            changed = override
        } else {
            apply(draft, to: &calendar.components[seriesIndex])
            changed = calendar.components[seriesIndex]
        }
        try await put(calendar, at: href, headers: etag.map { ["If-Match": $0] } ?? [:])
        let event = try mapped(changed, href: href, calendarID: calendarID)
        return occurrence == nil ? event : event.with(id: eventID)
    }

    func delete(eventID: String, calendarID: String) async throws {
        let (href, occurrence) = unpack(eventID)
        guard let occurrence else {
            var request = URLRequest(url: try url(href))
            request.httpMethod = "DELETE"
            let (data, response) = try await http.send(request)
            try check(response, data)
            return
        }
        var (calendar, etag) = try await resource(href)
        if let index = overrideIndex(in: calendar, for: occurrence) {
            calendar.components.remove(at: index)
        }
        if let series = calendar.components.firstIndex(where: { $0.name == "VEVENT" && $0.first("RECURRENCE-ID") == nil }) {
            let exdate = occurrenceProperty("EXDATE", occurrence, like: calendar.components[series])
            calendar.components[series].properties.append(exdate)
        }
        try await put(calendar, at: href, headers: etag.map { ["If-Match": $0] } ?? [:])
    }

    /// Sets the draft's fields on `vevent`, keeping everything else
    /// (UID, attendees, alarms). Empty fields are removed.
    private func apply(_ draft: RemoteEventDraft, to vevent: inout ICalComponent) {
        let zone = TimeZone(identifier: draft.timeZone) ?? timeZone
        if draft.isAllDay {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let afterLast = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: draft.end)) ?? draft.end
            vevent.set("DTSTART", ICalProperty(name: "DTSTART", parameters: ["VALUE": "DATE"], value: ICalendar.format(draft.start, "yyyyMMdd", in: zone)))
            vevent.set("DTEND", ICalProperty(name: "DTEND", parameters: ["VALUE": "DATE"], value: ICalendar.format(afterLast, "yyyyMMdd", in: zone)))
        } else {
            vevent.set("DTSTART", ICalProperty(name: "DTSTART", value: ICalendar.utcStamp(draft.start)))
            vevent.set("DTEND", ICalProperty(name: "DTEND", value: ICalendar.utcStamp(draft.end)))
        }
        vevent.set("DURATION", nil)
        vevent.set("DTSTAMP", ICalProperty(name: "DTSTAMP", value: ICalendar.utcStamp(Date())))
        vevent.set("SUMMARY", ICalProperty(name: "SUMMARY", text: draft.title))
        vevent.set("LOCATION", draft.location?.nilIfEmpty.map { ICalProperty(name: "LOCATION", text: $0) })
        vevent.set("DESCRIPTION", draft.notes?.nilIfEmpty.map { ICalProperty(name: "DESCRIPTION", text: $0) })
        vevent.set("URL", draft.url.map { ICalProperty(name: "URL", value: $0.absoluteString) })
        if let sequence = vevent.first("SEQUENCE").flatMap({ Int($0.value) }) {
            vevent.set("SEQUENCE", ICalProperty(name: "SEQUENCE", value: String(sequence + 1)))
        }
    }

    private func mapped(_ vevent: ICalComponent, href: String, calendarID: String) throws -> RemoteEvent {
        guard let event = event(from: vevent, href: href, calendarID: calendarID) else { throw OnlineCalendarError.unreachable }
        return event
    }

    // MARK: - Occurrences

    /// `20261214T070000Z` for a moment, `20261214` for a day.
    private func pack(_ value: ICalDateValue) -> String {
        value.isDate ? ICalendar.format(value.date, "yyyyMMdd", in: timeZone) : ICalendar.utcStamp(value.date)
    }

    private func unpack(_ eventID: String) -> (href: String, occurrence: String?) {
        guard let hash = eventID.lastIndex(of: "#") else { return (eventID, nil) }
        return (String(eventID[..<hash]), String(eventID[eventID.index(after: hash)...]))
    }

    private func overrideIndex(in calendar: ICalComponent, for occurrence: String) -> Int? {
        calendar.components.firstIndex { component in
            component.name == "VEVENT"
                && component.first("RECURRENCE-ID")?.dateValue(floatingIn: timeZone).map { pack($0) } == occurrence
        }
    }

    /// A RECURRENCE-ID or EXDATE for `occurrence` in the form of the
    /// master's DTSTART: a date, a time in its TZID, UTC, or floating.
    private func occurrenceProperty(_ name: String, _ occurrence: String, like series: ICalComponent) -> ICalProperty {
        let start = series.first("DTSTART")
        let probe = ICalProperty(name: name, value: occurrence)
        let moment = probe.dateValue(floatingIn: timeZone)?.date ?? Date()
        if start?.dateValue(floatingIn: timeZone)?.isDate == true || occurrence.count == 8 {
            return ICalProperty(name: name, parameters: ["VALUE": "DATE"], value: ICalendar.format(moment, "yyyyMMdd", in: timeZone))
        }
        if let tzid = start?.parameters["TZID"], let zone = TimeZone(identifier: tzid) {
            return ICalProperty(name: name, parameters: ["TZID": tzid], value: ICalendar.format(moment, "yyyyMMdd'T'HHmmss", in: zone))
        }
        if start?.value.hasSuffix("Z") == false {
            return ICalProperty(name: name, value: ICalendar.format(moment, "yyyyMMdd'T'HHmmss", in: timeZone))
        }
        return ICalProperty(name: name, value: ICalendar.utcStamp(moment))
    }

    // MARK: - HTTP

    private func url(_ href: String) throws -> URL {
        guard let url = URL(string: href, relativeTo: Self.server)?.absoluteURL else { throw OnlineCalendarError.notFound }
        return url
    }

    private func propfind(_ url: URL, depth: String, body: String) async throws -> [DAVResponse] {
        var request = URLRequest(url: url)
        request.httpMethod = "PROPFIND"
        request.setValue(depth, forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)
        let (data, response) = try await http.send(request)
        try check(response, data)
        guard let responses = CalDAVXML.responses(in: data) else { throw OnlineCalendarError.unreachable }
        return responses
    }

    /// The resource's VCALENDAR and its ETag.
    private func resource(_ href: String) async throws -> (ICalComponent, String?) {
        var request = URLRequest(url: try url(href))
        request.httpMethod = "GET"
        let (data, response) = try await http.send(request)
        try check(response, data)
        guard let calendar = ICalendar.parse(String(bytes: data, encoding: .utf8) ?? "").first(where: { $0.name == "VCALENDAR" }) else {
            throw OnlineCalendarError.unreachable
        }
        return (calendar, response.value(forHTTPHeaderField: "ETag"))
    }

    private func put(_ calendar: ICalComponent, at href: String, headers: [String: String]) async throws {
        var request = URLRequest(url: try url(href))
        request.httpMethod = "PUT"
        request.setValue("text/calendar; charset=utf-8", forHTTPHeaderField: "Content-Type")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = Data(ICalendar.serialize(calendar).utf8)
        let (data, response) = try await http.send(request)
        try check(response, data)
    }

    private func check(_ response: HTTPURLResponse, _ data: Data) throws {
        switch response.statusCode {
        case 200..<300:
            return
        case 404, 410:
            throw OnlineCalendarError.notFound
        case 412:
            throw OnlineCalendarError.rejected("The event was changed elsewhere. Refresh and try again.")
        case 429, 500...:
            throw OnlineCalendarError.unreachable
        default:
            throw OnlineCalendarError.rejected(Self.reason(in: data) ?? "Yandex Calendar refused the request (\(response.statusCode)).")
        }
    }

    /// The body as a short plain-text reason, nil when it is markup or empty.
    private static func reason(in data: Data) -> String? {
        let text = String((String(bytes: data, encoding: .utf8) ?? "").prefix(300)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasPrefix("<") else { return nil }
        return text
    }
}

private extension RemoteEvent {
    func with(id: String) -> RemoteEvent {
        RemoteEvent(
            id: id, calendarID: calendarID, title: title, start: start, end: end, isAllDay: isAllDay,
            location: location, notes: notes, url: url, joinURL: joinURL, attendees: attendees,
            isOwn: isOwn, pageURL: pageURL
        )
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
