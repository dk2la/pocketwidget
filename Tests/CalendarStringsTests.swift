import XCTest

/// The Calendar module's own string tables: every text in every language,
/// with the same placeholders.
@MainActor
final class CalendarStringsTests: XCTestCase {
    private func check(_ key: some Any, _ row: [String], placeholders allowed: Bool) {
        XCTAssertEqual(row.count, AppLanguage.allCases.count, "\(key)")
        XCTAssertFalse(row.contains(""), "\(key)")
        if allowed {
            let placeholders = row.map { $0.components(separatedBy: "%@").count }
            XCTAssertEqual(Set(placeholders).count, 1, "\(key) placeholders differ")
        } else {
            XCTAssertFalse(row.contains { $0.contains("%@") }, "\(key)")
        }
    }

    func testEveryTextIsTranslatedIntoEveryLanguage() {
        for key in AddCalKey.allCases { check(key, key.row, placeholders: true) }
        for key in CalSrcKey.allCases { check(key, key.row, placeholders: false) }
        for key in WeekGridKey.allCases { check(key, key.row, placeholders: false) }
        for key in CalErrKey.allCases { check(key, key.row, placeholders: false) }
    }

    func testEverySettingsTextIsTranslatedIntoEveryLanguage() {
        for key in CalSetKey.allCases { check(key, key.row, placeholders: false) }
    }
}
