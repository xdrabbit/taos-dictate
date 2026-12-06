import XCTest

/// Settings › Show what I said: under a translation on Speak, your own words in smaller type.
/// Uses -resultPreview (DEBUG): an English → Spanish result, no server.
final class ShowSaidTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private let said = "I'll be there at seven, save me a seat."

    private func launch(showSaid: String?) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiPreview", "-resultPreview", "-AppleLanguages", "(en)"]
        if let showSaid { app.launchArguments += ["-taos.dictate.show_said", showSaid] }
        app.launch()
        app.tabBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["Llego a las siete, guárdame un asiento."].waitForExistence(timeout: 5))
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }

    func testOnByDefault() {
        let app = launch(showSaid: nil)
        XCTAssertTrue(app.staticTexts[said].exists, "what was said shows under the translation")
        shot(app, "speak-show-said-on")
    }

    func testOffHidesIt() {
        let app = launch(showSaid: "NO")
        XCTAssertFalse(app.staticTexts[said].exists)
        XCTAssertTrue(app.buttons["Show original"].exists, "still one tap away")
        shot(app, "speak-show-said-off")
    }

    func testSettingIsThere() {
        let app = launch(showSaid: nil)
        app.tabBars.buttons.element(boundBy: app.tabBars.buttons.count - 1).tap()
        let toggle = app.switches["showSaid"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        XCTAssertEqual(toggle.value as? String, "1")
        shot(app, "settings-show-said")
    }
}
