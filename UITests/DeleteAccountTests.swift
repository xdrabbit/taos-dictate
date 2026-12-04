import XCTest

/// Settings › Delete account must ask first, and Cancel must leave everything alone.
/// Never confirms: that would call the real server.
final class DeleteAccountTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func run(language: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiPreview", "-AppleLanguages", "(\(language))"]
        app.launch()
        app.tabBars.buttons.element(boundBy: app.tabBars.buttons.count - 1).tap()

        let delete = app.buttons["deleteAccount"]
        var tries = 0
        while !delete.isHittable && tries < 8 { app.swipeUp(); tries += 1 }
        XCTAssertTrue(delete.isHittable, "Delete account is reachable in Settings")
        shot(app, "settings-\(language)")

        delete.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 3), "a confirmation appears first")
        XCTAssertEqual(alert.buttons.count, 2)
        shot(app, "confirm-\(language)")

        alert.buttons.element(boundBy: alert.buttons.count - 1).tap()  // the non-destructive one
        if alert.exists { alert.buttons.firstMatch.tap() }
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 1))
        XCTAssertTrue(delete.exists, "still signed in, still on Settings")
    }

    func testAsksFirstEnglish() { run(language: "en") }
    func testAsksFirstSpanish() { run(language: "es") }
}
