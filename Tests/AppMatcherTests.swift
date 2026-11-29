import XCTest

final class AppMatcherTests: XCTestCase {
    private func app(_ name: String) -> LaunchableApp {
        LaunchableApp(name: name, bundleID: nil, url: URL(fileURLWithPath: "/Applications/\(name).app"))
    }

    private lazy var installed = ["Telegram", "Safari", "Google Chrome", "Visual Studio Code", "Notes", "Mail", "Music", "TextEdit"]
        .map(app)

    private func names(_ phrase: String, running: [String] = []) -> [String] {
        AppMatcher.matches(phrase: phrase, installed: installed, running: running).map(\.name)
    }

    func testExactNameInEnglish() {
        XCTAssertEqual(names("open Telegram, write to Masha").first, "Telegram")
    }

    func testCyrillicTransliteration() {
        XCTAssertEqual(names("открой телеграм").first, "Telegram")
        XCTAssertEqual(names("запусти Сафари").first, "Safari")
        XCTAssertEqual(names("открой хром").first, "Google Chrome")
    }

    func testMultiWordAndPartialNames() {
        XCTAssertEqual(names("open visual studio code").first, "Visual Studio Code")
        XCTAssertEqual(names("open chrome").first, "Google Chrome")
    }

    func testSmallTyposStillMatch() {
        XCTAssertEqual(names("open telegramm").first, "Telegram")
    }

    func testUnrelatedPhraseMatchesNothing() {
        XCTAssertEqual(names("write her I'll be there at five"), [])
    }

    func testRunningAppsAreMarkedAndIncludedEvenIfNotInstalled() {
        let matches = AppMatcher.matches(phrase: "switch to Figma and Telegram", installed: installed, running: ["Figma", "Telegram"])
        let figma = matches.first { $0.name == "Figma" }
        XCTAssertEqual(figma?.isRunning, true)
        XCTAssertNil(figma?.app)
        let telegram = matches.first { $0.name == "Telegram" }
        XCTAssertEqual(telegram?.isRunning, true)
        XCTAssertNotNil(telegram?.app)
        XCTAssertEqual(matches.filter { $0.name == "Telegram" }.count, 1)
    }

    func testResultIsCapped() {
        let many = (1...30).map { app("Tool\($0)") }
        let matches = AppMatcher.matches(phrase: "open tool", installed: many, running: [], limit: 5)
        XCTAssertLessThanOrEqual(matches.count, 5)
    }
}
