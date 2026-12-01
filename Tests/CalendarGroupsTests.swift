import XCTest

/// How the picker groups calendars: by the system account they belong to.
@MainActor
final class CalendarGroupsTests: XCTestCase {
    private func calendar(_ id: String, account: String) -> CalendarInfo {
        CalendarInfo(id: id, title: id, sourceTitle: account, color: .blue)
    }

    func testCalendarsAreGroupedByAccountSortedByTitle() {
        let calendars = [
            calendar("Birthdays", account: "iCloud"),
            calendar("Exchange work", account: "Exchange"),
            calendar("Home", account: "iCloud"),
        ]

        let groups = CalendarGroups.make(calendars)

        XCTAssertEqual(groups.map(\.title), ["Exchange", "iCloud"])
        XCTAssertEqual(groups[1].calendars.map(\.title), ["Birthdays", "Home"])
    }
}
