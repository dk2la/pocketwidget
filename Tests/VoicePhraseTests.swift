import XCTest

/// What the transcript hands the command loop: trimmed, a leading "Pocket"
/// dropped (there is no wake word, but people say it anyway), and nothing
/// at all when nothing was said.
final class VoicePhraseTests: XCTestCase {
    func testKeepsAPlainCommand() {
        XCTAssertEqual(VoicePhrase.command(from: "open Telegram"), "open Telegram")
    }

    func testTrimsWhitespace() {
        XCTAssertEqual(VoicePhrase.command(from: "  open Telegram \n"), "open Telegram")
    }

    func testDropsALeadingPocket() {
        XCTAssertEqual(VoicePhrase.command(from: "Pocket, open Telegram"), "open Telegram")
        XCTAssertEqual(VoicePhrase.command(from: "pocket open Telegram"), "open Telegram")
        XCTAssertEqual(VoicePhrase.command(from: "Покет, открой Телеграм"), "открой Телеграм")
    }

    func testKeepsPocketInsideOrAsPartOfAWord() {
        XCTAssertEqual(VoicePhrase.command(from: "Pocketbook open"), "Pocketbook open")
        XCTAssertEqual(VoicePhrase.command(from: "open Pocket settings"), "open Pocket settings")
    }

    func testNothingSaidIsNoCommand() {
        XCTAssertNil(VoicePhrase.command(from: ""))
        XCTAssertNil(VoicePhrase.command(from: "   "))
        XCTAssertNil(VoicePhrase.command(from: "Pocket."))
    }
}
