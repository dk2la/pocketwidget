import XCTest

/// Where a file the page downloads lands in the Downloads folder.
final class WebClientDownloadTests: XCTestCase {
    private let folder = URL(fileURLWithPath: "/Users/test/Downloads", isDirectory: true)

    private func destination(_ name: String, taken: Set<String> = []) -> String {
        WebClientDownload.destination(suggestedFilename: name, in: folder) { taken.contains($0.lastPathComponent) }
            .lastPathComponent
    }

    func testFreeNameIsKept() {
        let url = WebClientDownload.destination(suggestedFilename: "plan.pdf", in: folder) { _ in false }
        XCTAssertEqual(url.path, "/Users/test/Downloads/plan.pdf")
    }

    func testTakenNameGetsACounterBeforeTheExtension() {
        XCTAssertEqual(destination("plan.pdf", taken: ["plan.pdf"]), "plan (1).pdf")
        XCTAssertEqual(destination("plan.pdf", taken: ["plan.pdf", "plan (1).pdf"]), "plan (2).pdf")
    }

    func testNameWithoutExtensionGetsACounterAtTheEnd() {
        XCTAssertEqual(destination("README", taken: ["README"]), "README (1)")
    }

    func testFolderPartsOfTheNameAreDropped() {
        XCTAssertEqual(destination("../../etc/passwd"), "passwd")
        XCTAssertEqual(destination("/tmp/evil.sh"), "evil.sh")
        XCTAssertEqual(destination("a/b/c.txt"), "c.txt")
    }

    func testColonsAndControlCharactersAreReplaced() {
        XCTAssertEqual(destination("12:30 notes.txt"), "12_30 notes.txt")
        XCTAssertEqual(destination("a\nb\u{0}.txt"), "a_b_.txt")
    }

    func testLeadingDotsDoNotHideTheFile() {
        XCTAssertEqual(destination(".bashrc"), "bashrc")
        XCTAssertEqual(destination("..."), "download")
    }

    func testEmptyNameBecomesDownload() {
        XCTAssertEqual(destination(""), "download")
        XCTAssertEqual(destination("   "), "download")
        XCTAssertEqual(destination("/"), "download")
    }

    func testVeryLongNamesAreShortenedButKeepTheirExtension() {
        let result = destination(String(repeating: "n", count: 400) + ".pdf")
        XCTAssertTrue(result.hasSuffix(".pdf"))
        XCTAssertLessThanOrEqual(result.utf8.count, 255)
    }
}
