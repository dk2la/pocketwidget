import XCTest

/// The Calendar module's behaviour over scripted calendar sources: merging
/// the system calendars with online accounts, the visibility choice, where
/// a save goes, and demo mode.
@MainActor
final class CalendarServiceTests: XCTestCase {
    private var defaults: UserDefaults!
    private var system: FakeCalendarSource!
    private var online: FakeCalendarSource!

    /// Fixed so day boundaries never depend on the machine running the tests.
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }()
    /// Tuesday 10 March 2026, noon UTC.
    private let now = Date(timeIntervalSince1970: 1_773_144_000)

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "CalendarServiceTests-\(UUID().uuidString)")
        system = FakeCalendarSource(
            id: CalendarSourceID.eventKit,
            calendars: [.fake("home", title: "Home", source: CalendarSourceID.eventKit)]
        )
        online = FakeCalendarSource(
            id: "acc1",
            calendars: [.fake(Self.work, title: "Work", source: "acc1")]
        )
    }

    private static let work = CalendarSourceID.qualified("work", in: "acc1")

    private func makeService(_ sources: [FakeCalendarSource]? = nil) async -> CalendarService {
        let service = CalendarService(
            sources: sources ?? [system, online],
            permission: system,
            defaults: defaults,
            calendar: calendar,
            now: { [now] in now }
        )
        await service.settle()
        await service.refresh()
        return service
    }

    /// `hour` o'clock on `day` March 2026, UTC.
    private func march(_ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
    }

    private func event(
        _ title: String, day: Int, hour: Int, hours: Int = 1, calendar: String, source: String, id: String? = nil
    ) -> CalendarEvent {
        .fake(
            id: id ?? "\(source)-\(title)-\(day)-\(hour)",
            title: title,
            start: march(day, hour),
            end: march(day, hour + hours),
            calendar: calendar,
            source: source
        )
    }

    private func titles(on day: Int, in service: CalendarService) -> [String] {
        service.events(forDay: march(day)).map(\.title)
    }

    // MARK: Merging

    func testEventsFromSeveralSourcesAreMergedAndGroupedByDay() async {
        system.storedEvents = [
            event("Dentist", day: 10, hour: 15, calendar: "home", source: system.id),
            event("Gym", day: 11, hour: 8, calendar: "home", source: system.id),
        ]
        online.storedEvents = [
            event("Standup", day: 10, hour: 9, calendar: Self.work, source: online.id),
        ]
        let service = await makeService()

        XCTAssertEqual(service.access, .granted)
        XCTAssertEqual(titles(on: 10, in: service), ["Standup", "Dentist"])
        XCTAssertEqual(titles(on: 11, in: service), ["Gym"])
        XCTAssertEqual(Set(service.calendars.map(\.id)), ["home", Self.work])
    }
}
