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

    func testPartsSplitOnCommasAndConnectors() {
        XCTAssertEqual(
            VoicePhrase.parts(of: "open Telegram, open the chat with Masha and then write her: hi"),
            ["open Telegram", "open the chat with Masha", "write her: hi"]
        )
        XCTAssertEqual(VoicePhrase.parts(of: "открой Телеграм и потом напиши Маше, затем отправь"), ["открой Телеграм", "напиши Маше", "отправь"])
        XCTAssertEqual(VoicePhrase.parts(of: "open Safari then search cats"), ["open Safari", "search cats"])
        XCTAssertEqual(VoicePhrase.parts(of: "open Android Studio"), ["open Android Studio"], "\"and\" inside a word is no connector")
    }
}
