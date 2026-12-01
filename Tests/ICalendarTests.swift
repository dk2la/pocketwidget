import XCTest

/// The small iCalendar (RFC 5545) reader and writer the CalDAV client uses.
final class ICalendarTests: XCTestCase {
    private let moscow = TimeZone(identifier: "Europe/Moscow")!
    private let utc = TimeZone(identifier: "UTC")!

    func testUnfoldsLinesAndReadsParameters() throws {
        let text = """
        BEGIN:VCALENDAR\r
        BEGIN:VEVENT\r
        SUMMARY:Planning with a very long title that the server folded on\r
          two lines\r
        ATTENDEE;CN="Doe, Jane";PARTSTAT=ACCEPTED:mailto:jane@example.com\r
        END:VEVENT\r
        END:VCALENDAR\r

        """
        let calendar = try XCTUnwrap(ICalendar.parse(text).first)
        let event = try XCTUnwrap(calendar.components.first)
        XCTAssertEqual(event.name, "VEVENT")
        XCTAssertEqual(event.first("SUMMARY")?.text, "Planning with a very long title that the server folded on two lines")
        let attendee = try XCTUnwrap(event.first("ATTENDEE"))
        XCTAssertEqual(attendee.parameters["CN"], "Doe, Jane")
        XCTAssertEqual(attendee.parameters["PARTSTAT"], "ACCEPTED")
        XCTAssertEqual(attendee.value, "mailto:jane@example.com")
    }

    func testUnescapesText() throws {
        let text = "BEGIN:VEVENT\nDESCRIPTION:Line one\\nLine two\\, with comma\\; semi \\\\ slash\nEND:VEVENT\n"
        let event = try XCTUnwrap(ICalendar.parse(text).first)
        XCTAssertEqual(event.first("DESCRIPTION")?.text, "Line one\nLine two, with comma; semi \\ slash")
    }

    func testReadsDatesWithZoneUTCFloatingAndAllDay() throws {
        let text = """
        BEGIN:VEVENT
        DTSTART;TZID=Europe/Moscow:20261201T090000
        DTEND:20261201T070000Z
        DTSTAMP:20261201T090000
        X-DAY;VALUE=DATE:20261201
        END:VEVENT
        """
        let event = try XCTUnwrap(ICalendar.parse(text).first)
        let zoned = try XCTUnwrap(event.first("DTSTART")?.dateValue(floatingIn: utc))
        XCTAssertEqual(zoned.date, date(2026, 12, 1, 6, 0, in: utc))
        XCTAssertFalse(zoned.isDate)
        let inUTC = try XCTUnwrap(event.first("DTEND")?.dateValue(floatingIn: moscow))
        XCTAssertEqual(inUTC.date, date(2026, 12, 1, 7, 0, in: utc))
        let floating = try XCTUnwrap(event.first("DTSTAMP")?.dateValue(floatingIn: moscow))
        XCTAssertEqual(floating.date, date(2026, 12, 1, 6, 0, in: utc))
        let day = try XCTUnwrap(event.first("X-DAY")?.dateValue(floatingIn: moscow))
        XCTAssertTrue(day.isDate)
        XCTAssertEqual(day.date, date(2026, 12, 1, 0, 0, in: moscow))
    }

    func testReadsDurations() {
        XCTAssertEqual(ICalendar.duration("PT1H30M"), DateComponents(day: 0, hour: 1, minute: 30, second: 0))
        XCTAssertEqual(ICalendar.duration("P2D"), DateComponents(day: 2, hour: 0, minute: 0, second: 0))
        XCTAssertEqual(ICalendar.duration("P1W"), DateComponents(day: 7, hour: 0, minute: 0, second: 0))
        XCTAssertNil(ICalendar.duration("nonsense"))
    }

    func testWritesEscapedAndFoldedLinesThatReadBack() throws {
        let long = String(repeating: "Привет, мир; ", count: 10)
        let event = ICalComponent(name: "VEVENT", properties: [
            ICalProperty(name: "SUMMARY", text: long),
            ICalProperty(name: "DTSTART", parameters: ["TZID": "Europe/Moscow"], value: "20261201T090000"),
        ])
        let written = ICalendar.serialize(event)
        for line in written.components(separatedBy: "\r\n") {
            XCTAssertLessThanOrEqual(line.utf8.count, 75)
        }
        XCTAssertTrue(written.contains("SUMMARY:Привет\\, мир\\; "))
        let readBack = try XCTUnwrap(ICalendar.parse(written).first)
        XCTAssertEqual(readBack.first("SUMMARY")?.text, long)
        XCTAssertEqual(readBack.first("DTSTART")?.parameters["TZID"], "Europe/Moscow")
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, in zone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
}
