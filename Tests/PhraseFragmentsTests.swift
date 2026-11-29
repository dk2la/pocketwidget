import XCTest

final class PhraseFragmentsTests: XCTestCase {
    func testCleanStripsALeadingWakeWord() {
        XCTAssertEqual(VoicePhrase.clean("Pocket, open Telegram."), "open Telegram.")
        XCTAssertEqual(VoicePhrase.clean("  pocket open Safari"), "open Safari")
        XCTAssertEqual(VoicePhrase.clean("Покет: открой Телеграм"), "открой Телеграм")
        XCTAssertEqual(VoicePhrase.clean("POCKET! quit Music"), "quit Music")
        XCTAssertEqual(VoicePhrase.clean("open Pocket settings"), "open Pocket settings", "only a leading one")
        XCTAssertEqual(VoicePhrase.clean("Pocketbook"), "Pocketbook", "not a prefix of another word")
        XCTAssertEqual(VoicePhrase.clean("Pocket"), "")
    }

    func testPlanExampleGivesTheMessageAndTheName() {
        let candidates = PhraseFragments.candidates(
            from: "open Telegram, open the chat with Masha, write her: I'll be there at five"
        )
        XCTAssertTrue(candidates.contains("I'll be there at five"))
        XCTAssertTrue(candidates.contains("Masha"))
        XCTAssertEqual(candidates.first, "I'll be there at five", "text after a colon comes first")
        XCTAssertEqual(Set(candidates).count, candidates.count, "no duplicates")
        XCTAssertFalse(candidates.contains { $0.hasSuffix(",") || $0.hasPrefix(" ") }, "edges are trimmed")
    }

    func testCueWordsWithoutAColon() {
        let candidates = PhraseFragments.candidates(from: "search for cheap flights to Rome")
        XCTAssertTrue(candidates.contains("cheap flights to Rome"))
        XCTAssertEqual(candidates.first, "cheap flights to Rome")
    }

    func testRussian() {
        let candidates = PhraseFragments.candidates(from: "открой Телеграм, найди Машу, напиши ей буду в пять.")
        XCTAssertTrue(candidates.contains("буду в пять"), "after «напиши ей», final period trimmed")
        XCTAssertTrue(candidates.contains("Машу"))
        XCTAssertTrue(candidates.contains("Телеграм"))
    }

    func testInnerPunctuationAndCasingAreKept() {
        let candidates = PhraseFragments.candidates(from: "type: Hello, World!")
        XCTAssertEqual(candidates.first, "Hello, World")
    }

    func testCapsLongPhrases() {
        let phrase = (1...40).map { "word\($0)" }.joined(separator: " ")
        let candidates = PhraseFragments.candidates(from: phrase)
        XCTAssertLessThanOrEqual(candidates.count, 120)
        XCTAssertTrue(candidates.contains("word40"), "short spans at the end survive the cap")
    }

    func testEmptyPhraseHasNoCandidates() {
        XCTAssertEqual(PhraseFragments.candidates(from: "  "), [])
    }
}
