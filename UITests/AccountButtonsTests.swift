import XCTest

/// Settings: the privacy policy opens inside TAOS, and one tap can't sign you out.
final class AccountButtonsTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func settings(_ lang: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiPreview", "-AppleLanguages", "(\(lang))"]
        app.launch()
        app.tabBars.buttons.element(boundBy: app.tabBars.buttons.count - 1).tap()
        return app
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }

    func testPrivacyOpensInsideTheApp() {
        let app = settings("en")
        XCTAssertTrue(app.buttons["privacy"].waitForExistence(timeout: 5)); shot("settings-en")
        app.buttons["privacy"].tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(app.state, .runningForeground, "still in TAOS, not Safari")
        let text = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'privacy'")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 30), "the policy itself loads")
        sleep(1); shot("privacy-en")
        let done = app.buttons.matching(NSPredicate(format: "label IN {'Done', 'Close', 'OK', 'Listo', 'Cerrar'}")).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5)); done.tap()
        XCTAssertTrue(app.buttons["privacy"].waitForExistence(timeout: 5))
    }

    private func checkSignOut(_ lang: String, title: String, cancel: String) {
        let app = settings(lang)
        let out = app.buttons["signOut"]
        for _ in 0..<8 where !(out.exists && out.isHittable) { app.swipeUp() }
        out.tap()
        let ask = app.alerts[title]
        XCTAssertTrue(ask.waitForExistence(timeout: 5), "asks first")
        shot("signout-\(lang)")
        ask.buttons[cancel].tap()
        XCTAssertTrue(ask.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.firstMatch.exists, "still signed in")
    }

    func testSignOutAsksEnglish() { checkSignOut("en", title: "Sign out of TAOS?", cancel: "Cancel") }
    func testSignOutAsksSpanish() { checkSignOut("es", title: "¿Cerrar sesión en TAOS?", cancel: "Cancelar") }
}
