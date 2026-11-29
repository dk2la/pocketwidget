import XCTest

/// What the page's injected script tells Pocket: notifications the page
/// raises, as a plain dictionary through `WKScriptMessageHandler`.
final class WebClientBridgeTests: XCTestCase {
    func testNotificationPayloadIsDecoded() {
        let payload: [String: Any] = ["kind": "notification", "title": "Anna", "body": "Lunch?", "tag": "chat-1"]
        XCTAssertEqual(
            WebClientBridge.decode(payload),
            WebClientBridge.Notification(title: "Anna", body: "Lunch?", tag: "chat-1")
        )
    }

    func testMissingTagAndBodyDefaultToEmpty() {
        let payload: [String: Any] = ["kind": "notification", "title": "Anna"]
        XCTAssertEqual(WebClientBridge.decode(payload), WebClientBridge.Notification(title: "Anna", body: "", tag: ""))
    }

    func testTextIsTrimmed() {
        let payload: [String: Any] = ["kind": "notification", "title": "  Anna\n", "body": " hi  "]
        XCTAssertEqual(WebClientBridge.decode(payload)?.title, "Anna")
        XCTAssertEqual(WebClientBridge.decode(payload)?.body, "hi")
    }

    func testNotificationWithoutAnyTextIsDropped() {
        XCTAssertNil(WebClientBridge.decode(["kind": "notification", "title": " ", "body": ""] as [String: Any]))
        XCTAssertNil(WebClientBridge.decode(["kind": "notification"] as [String: Any]))
    }

    func testBodyAloneIsEnough() {
        let payload: [String: Any] = ["kind": "notification", "title": "", "body": "New message"]
        XCTAssertEqual(WebClientBridge.decode(payload)?.body, "New message")
    }

    func testUnknownKindIsIgnored() {
        XCTAssertNil(WebClientBridge.decode(["kind": "something", "title": "Anna"] as [String: Any]))
        XCTAssertNil(WebClientBridge.decode(["title": "Anna"] as [String: Any]))
    }

    func testNonDictionaryBodiesAreIgnored() {
        XCTAssertNil(WebClientBridge.decode("Anna"))
        XCTAssertNil(WebClientBridge.decode(42))
        XCTAssertNil(WebClientBridge.decode(["notification"]))
    }

    func testWrongFieldTypesAreIgnored() {
        XCTAssertNil(WebClientBridge.decode(["kind": "notification", "title": 5, "body": ["x"]] as [String: Any]))
    }

    func testHugeTextIsCapped() {
        let long = String(repeating: "a", count: 10_000)
        let decoded = WebClientBridge.decode(["kind": "notification", "title": long, "body": long, "tag": long] as [String: Any])
        XCTAssertEqual(decoded?.title.count, WebClientBridge.maxTitleLength)
        XCTAssertEqual(decoded?.body.count, WebClientBridge.maxBodyLength)
        XCTAssertEqual(decoded?.tag.count, WebClientBridge.maxTagLength)
    }

    func testScriptPostsToTheNamedHandlerAndGrantsPermission() {
        let script = WebClientBridge.notificationScript
        XCTAssertTrue(script.contains("window.webkit.messageHandlers.\(WebClientBridge.handlerName)"))
        XCTAssertTrue(script.contains("'granted'"))
        XCTAssertTrue(script.contains("kind: 'notification'"))
        XCTAssertFalse(script.contains("HANDLER"), "the handler placeholder must be filled in")
    }

    // MARK: App badge

    func testBadgeCountIsDecoded() {
        XCTAssertEqual(WebClientBridge.decodeBadge(["kind": "badge", "count": 5] as [String: Any]), 5)
        XCTAssertEqual(WebClientBridge.decodeBadge(["kind": "badge", "count": 0] as [String: Any]), 0)
        XCTAssertEqual(WebClientBridge.decodeBadge(["kind": "badge", "count": 2.7] as [String: Any]), 2)
    }

    func testNonsenseBadgesAreIgnored() {
        XCTAssertNil(WebClientBridge.decodeBadge(["kind": "badge"] as [String: Any]))
        XCTAssertNil(WebClientBridge.decodeBadge(["kind": "badge", "count": -1] as [String: Any]))
        XCTAssertNil(WebClientBridge.decodeBadge(["kind": "badge", "count": "5"] as [String: Any]))
        XCTAssertNil(WebClientBridge.decodeBadge(["kind": "badge", "count": Double.nan] as [String: Any]))
        XCTAssertNil(WebClientBridge.decodeBadge(["kind": "notification", "count": 5] as [String: Any]))
        XCTAssertNil(WebClientBridge.decode(["kind": "badge", "count": 5] as [String: Any]))
    }

    func testScriptReplacesTheAppBadge() {
        let script = WebClientBridge.notificationScript
        XCTAssertTrue(script.contains("'setAppBadge'"))
        XCTAssertTrue(script.contains("'clearAppBadge'"))
        XCTAssertTrue(script.contains("kind: 'badge'"))
    }
}
