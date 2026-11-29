import XCTest

/// The Chats module in the widget: reached from Settings → Accounts, and
/// Mattermost's server step. Nothing here loads a real messenger — the run
/// starts on a throwaway defaults suite with no accounts.
///
/// Same ground rules as WidgetSmokeUITests: borderless panels, so
/// everything is found by identifier through `descendants(matching:)`, with
/// generous waits for a slow runner.
final class ChatsModuleUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launchPocket(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"] + extra
        app.launch()
        addTeardownBlock { @MainActor in app.terminate() }
        return app
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    /// Opens Settings on its Accounts page and returns the panel.
    @MainActor
    private func openAccounts(in app: XCUIApplication) -> XCUIElement {
        let icon = element("strip.icon.settings", in: app)
        XCTAssertTrue(icon.waitForExistence(timeout: 20), "Settings icon did not appear")
        icon.click()
        let panel = element("panel.settings", in: app)
        XCTAssertTrue(panel.waitForExistence(timeout: 10), "Settings panel did not open")
        let page = element("settings.page.accounts", in: app)
        XCTAssertTrue(page.waitForExistence(timeout: 5), "Accounts page button missing")
        page.click()
        return panel
    }

    /// The Chats section closes the page, below Email: scroll it into view.
    @MainActor
    private func reveal(_ target: XCUIElement, in panel: XCUIElement) {
        XCTAssertTrue(target.waitForExistence(timeout: 10), "\(target) missing")
        for _ in 0..<8 where !target.isHittable {
            panel.scroll(byDeltaX: 0, deltaY: -300)
        }
    }

    /// "Add account" turns the (off by default) Chats module on and opens it
    /// on the messenger picker.
    @MainActor
    func testAddAccountOpensTheChatsModuleOnItsMessengerPicker() {
        let app = launchPocket()
        XCTAssertFalse(element("strip.icon.chats", in: app).exists, "Chats is on a fresh install")

        let panel = openAccounts(in: app)
        let add = element("settings.chats.add", in: app)
        reveal(add, in: panel)
        add.click()

        XCTAssertTrue(element("strip.icon.chats", in: app).waitForExistence(timeout: 10), "Chats did not come on")
        XCTAssertTrue(element("panel.module.chats", in: app).waitForExistence(timeout: 10), "Chats panel did not open")
        // Brand names are not translated, so the picker names them in any language.
        let telegram = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] %@", "Telegram"))
            .firstMatch
        XCTAssertTrue(telegram.waitForExistence(timeout: 10), "messenger picker did not show Telegram")
    }

    /// Mattermost is self-hosted: its tile asks for the server address
    /// before any page loads.
    @MainActor
    func testMattermostAsksForItsServerAddress() {
        let app = launchPocket()
        let panel = openAccounts(in: app)
        let add = element("settings.chats.add", in: app)
        reveal(add, in: panel)
        add.click()
        XCTAssertTrue(element("panel.module.chats", in: app).waitForExistence(timeout: 10), "Chats panel did not open")

        let mattermost = app.descendants(matching: .button)
            .matching(NSPredicate(format: "label CONTAINS[c] %@", "Mattermost"))
            .firstMatch
        XCTAssertTrue(mattermost.waitForExistence(timeout: 10), "messenger picker did not show Mattermost")
        mattermost.click()
        XCTAssertTrue(element("chats.mattermost.server", in: app).waitForExistence(timeout: 10), "no server address field")
    }
}
