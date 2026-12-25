import XCTest

/// How the picker groups calendars: by the system account they belong to.
@MainActor
final class CalendarGroupsTests: XCTestCase {
    private func calendar(_ id: String, account: String) -> CalendarInfo {
        CalendarInfo(id: id, title: id, sourceTitle: account, color: .blue)
    }

    func testCalendarsAreGroupedByAccountSortedByTitle() {
        let service = CalendarService(sources: [], defaults: UserDefaults(suiteName: "CalendarGroupsTests")!)
        service.enterDemo(calendars: [
            calendar("Birthdays", account: "iCloud"),
            calendar("Exchange work", account: "Exchange"),
            calendar("Home", account: "iCloud"),
        ], events: [])

        XCTAssertEqual(service.sourceAccounts, ["Exchange", "iCloud"])
        XCTAssertEqual(service.calendars(in: "iCloud").map(\.title), ["Birthdays", "Home"])
    }
}
