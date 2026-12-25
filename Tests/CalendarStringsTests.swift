import XCTest

/// The Calendar module's own string table: every text in every language,
/// with the same placeholders.
@MainActor
final class CalendarStringsTests: XCTestCase {
    func testEveryTextIsTranslatedIntoEveryLanguage() {
        let formats: Set<CalendarKey> = [.addCalStepAddAccount, .addCalStepYandexServer]
        for key in CalendarKey.allCases {
            XCTAssertEqual(key.row.count, AppLanguage.allCases.count, "\(key)")
            XCTAssertFalse(key.row.contains(""), "\(key)")
            let placeholders = key.row.map { $0.components(separatedBy: "%@").count - 1 }
            XCTAssertEqual(Set(placeholders), [formats.contains(key) ? 1 : 0], "\(key) placeholders")
        }
    }
}
