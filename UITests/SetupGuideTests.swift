import XCTest

/// The guided setup, walked the way a new person would.
final class SetupGuideTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }

    private func app(_ lang: String, _ args: [String] = ["-setupPreview"]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = args + ["-AppleLanguages", "(\(lang))"]
        return app
    }

    private func see(_ e: XCUIElement, _ what: String, _ t: TimeInterval = 8) { XCTAssertTrue(e.waitForExistence(timeout: t), what) }
    private func noRawKeys(_ app: XCUIApplication) {
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'setup.'")).firstMatch.exists)
    }

    /// Asks for the mic, then "just the app" ends it: no keyboard needed.
    func testAppOnly() {
        let app = app("en")
        app.resetAuthorizationStatus(for: .microphone)
        app.launch()
        see(app.staticTexts["Let TAOS hear you"], "mic first"); shot("1-mic")
        if app.frame.width > 700 { XCTAssertTrue(app.staticTexts["Your iPad will ask about the microphone. Tap Allow."].exists, "names the right device") }
        app.buttons["setup.next"].tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons.matching(NSPredicate(format: "label IN {'Allow', 'Permitir'}")).firstMatch
        see(allow, "iPhone asks"); shot("1b-allow"); allow.tap()
        see(app.staticTexts["Want TAOS in your messages too?"], "then the choice"); shot("2-choice"); noRawKeys(app)
        app.buttons["setup.no"].tap()
        see(app.staticTexts["You're all set"], "done"); shot("5-done")
        app.buttons["setup.next"].tap()
        see(app.tab(4), "into the app")
    }

    /// The real Settings page has what the pictures promise, and TAOS comes back where it was.
    func testSettingsStep() {
        let app = app("en"); app.launch()
        see(app.staticTexts["Want TAOS in your messages too?"], "choice"); app.buttons["setup.next"].tap()
        see(app.staticTexts["Turn on the keyboard"], "settings step"); shot("3-settings"); noRawKeys(app)
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.terminate()   // as on a new phone, not wherever Settings was left
        app.buttons["setup.next"].tap()
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 10)); sleep(3); shot("3b-iphone-settings")
        func row(_ name: String) -> XCUIElement {
            settings.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ",")).firstMatch
        }
        func tapRow(_ name: String) {
            for _ in 0..<8 where !(row(name).exists && row(name).isHittable) { settings.swipeUp() }
            see(row(name), "\(name) in Settings")
            if row(name).frame.midY > settings.frame.height * 0.8 { settings.swipeUp(velocity: .slow) }   // out from under the search bar
            row(name).tap(); sleep(2)
        }
        // iOS opens TAOS's page, or, when Settings wasn't running, sometimes its main list.
        if !row("Keyboards").exists && !row("Teclados").exists { tapRow("Apps"); shot("3b2-apps"); tapRow("TAOS"); shot("3b3-taos") }
        tapRow(row("Teclados").exists ? "Teclados" : "Keyboards"); shot("3c-iphone-keyboards")
        let taos = settings.switches.matching(NSPredicate(format: "label CONTAINS 'TAOS'")).firstMatch
        see(taos, "a TAOS switch")
        // Full Access appears once TAOS is on, the order the guide gives.
        if taos.value as? String == "0" { taos.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
        see(settings.switches.matching(NSPredicate(format: "label CONTAINS 'Full Access' OR label CONTAINS[c] 'acceso total' OR label CONTAINS[c] 'acceso completo'")).firstMatch, "a Full Access switch"); shot("3c2-on")
        app.activate(); see(app.staticTexts["Try it here"], "straight on to the practice step"); shot("3d-back")
    }

    /// Practice: hold the globe, choose TAOS, and the screen notices.
    func testPractice() {
        let app = app("en"); app.launch()
        see(app.staticTexts["Want TAOS in your messages too?"], "choice"); app.buttons["setup.next"].tap()
        see(app.buttons["setup.already"], "settings step"); app.buttons["setup.already"].tap()
        see(app.staticTexts["Try it here"], "practice"); sleep(4); shot("4-practice")
        // The phone may bring up the last keyboard used here: TAOS already, or Apple's.
        let on = app.staticTexts["The TAOS keyboard is on"]
        XCTAssertTrue(on.exists || app.keyboards.firstMatch.exists, "a keyboard comes up by itself")
        if !on.exists {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 41, dy: app.frame.height - 34)).press(forDuration: 1.2)
            sleep(1); shot("4b-list")
            let taos = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'TAOS'")).allElementsBoundByIndex.last { $0.isHittable && $0.frame.minY > app.frame.height / 2 }
            taos?.tap()
        }
        see(on, "notices the TAOS keyboard"); sleep(1); shot("4c-on")
    }

    func testSpanish() {
        let app = app("es"); app.launch()
        see(app.staticTexts["¿Quieres TAOS también en tus mensajes?"], "choice"); shot("es-2"); app.buttons["setup.next"].tap()
        see(app.staticTexts["Activa el teclado"], "settings step"); shot("es-3"); noRawKeys(app)
        app.buttons["setup.already"].tap()
        see(app.staticTexts["Pruébalo aquí"], "practice"); sleep(2); shot("es-4"); noRawKeys(app)
    }

    /// Settings › TAOS keyboard opens the same guide, and Skip closes it.
    func testFromSettings() {
        let app = app("en", ["-uiPreview"]); app.launch()
        app.tab(4).tap()
        let b = app.buttons["setup.guide"]
        for _ in 0..<8 where !(b.exists && b.isHittable) { app.swipeUp() }
        b.tap()
        see(app.buttons["setup.skip"], "guide opens"); app.buttons["setup.skip"].tap()
        see(b, "back in Settings")
    }
}
