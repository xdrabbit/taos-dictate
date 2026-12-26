import XCTest

/// How to use TAOS: from the ? on Speak and from Settings, in both languages.
final class HelpTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(_ lang: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiPreview", "-AppleLanguages", "(\(lang))"]
        app.launch()
        app.tabBars.buttons.element(boundBy: 0).tap()
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }

    private func check(_ lang: String, firstStep: String, keyboardTitle: String, keyboardStep: String) {
        let app = launch(lang)
        app.buttons["helpButton"].tap()
        let first = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", firstStep)).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5), "opens on how to dictate")
        shot(app, "help-speak-\(lang)")
        app.staticTexts[keyboardTitle].firstMatch.tap()
        let kb = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", keyboardStep)).firstMatch
        XCTAssertTrue(kb.waitForExistence(timeout: 5))
        XCTAssertTrue(first.waitForNonExistence(timeout: 3), "one topic open at a time")
        // Every string is translated: no raw keys on screen.
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'help.'")).firstMatch.exists)
        shot(app, "help-keyboard-\(lang)")
    }

    func testEnglish() {
        check("en", firstStep: "tap the mic and talk", keyboardTitle: "Dictate in any app", keyboardStep: "to switch to TAOS")
    }

    func testSpanish() {
        check("es", firstStep: "toca el micrófono y habla", keyboardTitle: "Dicta en cualquier app", keyboardStep: "para cambiar a TAOS")
    }

    func testFromSettings() {
        let app = launch("en")
        app.tabBars.buttons.element(boundBy: app.tabBars.buttons.count - 1).tap()
        app.buttons["help"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Speak instead of typing"].waitForExistence(timeout: 5))
        shot(app, "help-settings-en")
    }
}
