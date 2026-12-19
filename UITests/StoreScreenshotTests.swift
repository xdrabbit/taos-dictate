import XCTest

/// App Store screenshots, signed in as App Review's demo account, from real server
/// replies. Not part of the normal test run: needs TEST_RUNNER_TAOS_REVIEW_PASSWORD
/// and TEST_RUNNER_SHOT_DIR (a folder with speak_*.json saved from the server).
/// Run scripts/store-screenshots.sh.
final class StoreScreenshotTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private static let tabNames = [["Speak", "Dictar"], ["Live", "En vivo"], ["Notebooks", "Cuadernos"],
                                   ["Decoder", "Descifrar"], ["Settings", "Ajustes"]]

    /// A tab button: bottom tab bar on iPhone, top bar on iPad. Found by label, and of the
    /// matches the one nearest a screen edge ("Descifrar" is also the Decode button).
    private func tab(_ app: XCUIApplication, _ i: Int) -> XCUIElement {
        let names = Self.tabNames[i].map { "'\($0)'" }.joined(separator: ", ")
        let all = app.buttons.matching(NSPredicate(format: "label IN {\(names)}")).allElementsBoundByIndex
        let h = app.frame.height
        return all.filter { $0.exists && $0.isHittable }
            .min { min($0.frame.minY, h - $0.frame.maxY) < min($1.frame.minY, h - $1.frame.maxY) }
            ?? app.buttons[Self.tabNames[i][0]]
    }

    private func launch(_ lang: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        let locale = lang == "es" ? "es_MX" : "en_US"
        app.launchArguments = ["-AppleLanguages", "(\(lang))", "-AppleLocale", locale] + extra
        app.launch()
        signInIfNeeded(app)
        tab(app, 0).tap()   // the app reopens on the last tab used
        return app
    }

    /// Demo account sign-in, then the consent screen, the first time only.
    private func signInIfNeeded(_ app: XCUIApplication) {
        let tabs = app.buttons.matching(NSPredicate(format: "label IN {'Settings', 'Ajustes'}")).firstMatch
        let email = app.textFields.firstMatch
        let secure = app.secureTextFields.firstMatch
        _ = tabs.waitForExistence(timeout: 4)
        if !tabs.exists && email.exists && !secure.exists {
            email.tap(); email.typeText("appreview@taoslite.com")
            app.buttons.matching(NSPredicate(format: "label IN {'Send code', 'Enviar código'}")).firstMatch.tap()
            XCTAssertTrue(secure.waitForExistence(timeout: 3))
            secure.tap(); secure.typeText(env["TAOS_REVIEW_PASSWORD"] ?? "")
            app.buttons.matching(NSPredicate(format: "label IN {'Sign in', 'Entrar'}")).firstMatch.tap()
        }
        let agree = app.buttons.matching(NSPredicate(format: "label IN {'I agree, continue', 'Acepto, continuar'}")).firstMatch
        if agree.waitForExistence(timeout: 8) { agree.tap() }
        XCTAssertTrue(tabs.waitForExistence(timeout: 10), "signed in")
    }

    private func reply(_ file: String) throws -> String {
        let dir = try XCTUnwrap(env["SHOT_DIR"], "set TEST_RUNNER_SHOT_DIR")
        return try String(contentsOfFile: dir + "/" + file, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func encoded(_ file: String) throws -> String {
        Data(try reply(file).utf8).base64EncodedString()
    }

    private func run(_ lang: String) throws {
        let other = lang == "en" ? "es" : "en"

        // 1. Recording: the big mic, timer running.
        var app = launch(lang, ["-screenshotSource", lang])
        app.buttons[lang == "en" ? "Start recording" : "Empezar a grabar"].firstMatch.tap()
        sleep(7)
        shot("1-recording-\(lang)")
        app.terminate()

        // 2. Same language, cleaned up.
        app = launch(lang, ["-screenshotSource", lang, "-screenshotResult", try encoded("speak_\(lang)_same.json")])
        sleep(2); app.swipeUp(); sleep(1)
        shot("2-clean-\(lang)")
        app.terminate()

        // 3. Translated into the other language.
        app = launch(lang, ["-screenshotSource", lang, "-screenshotResult", try encoded("speak_\(lang)_to_\(other).json")])
        sleep(2); app.swipeUp(); sleep(1)
        shot("3-translate-\(lang)")
        app.terminate()

        // 5. Decoder: a messy message in the other language, decoded by the server.
        app = launch(lang)
        tab(app, 3).tap()
        let box = app.textViews.firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        box.tap(); box.typeText(try reply("decode_input_\(other).txt"))
        app.buttons.matching(NSPredicate(format: "label IN {'Decode', 'Descifrar'}")).allElementsBoundByIndex
            .filter { $0.isHittable }.max { $0.frame.width < $1.frame.width }?.tap()   // the wide button, not the tab
        sleep(15)
        shot("5a-decoder-\(lang)")
        app.swipeUp(); sleep(1)
        shot("5b-decoder-\(lang)")
        app.terminate()

        // 4. The keyboard on its own (placed into a chat in the frame).
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(lang))", "-kbPreview", "-kbFullAccess"]
        app.launch(); sleep(2)
        shot("4-keyboard-\(lang)")
        app.terminate()
    }

    /// Just the keyboard frame (quick to redo).
    func testKeyboardOnly() throws {
        for lang in ["en", "es"] {
            let app = XCUIApplication()
            app.launchArguments = ["-AppleLanguages", "(\(lang))", "-kbPreview", "-kbFullAccess"]
            app.launch(); sleep(2)
            shot("4-keyboard-\(lang)")
            app.terminate()
        }
    }

    /// iPad check, not for the store: every tab in landscape, plus a result and the keyboard.
    func testLandscapeTour() throws {
        let app = launch("en", ["-resultPreview"])
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        for i in 0..<Self.tabNames.count {
            tab(app, i).tap(); sleep(2)
            shot("land-\(i)-\(Self.tabNames[i][0].lowercased())")
        }
        tab(app, 0).tap(); sleep(1)
        app.buttons[ "Start recording"].firstMatch.tap(); sleep(3)
        shot("land-0b-recording")
        app.terminate()

        let kb = XCUIApplication()
        kb.launchArguments = ["-AppleLanguages", "(en)", "-kbPreview", "-kbFullAccess"]
        kb.launch(); sleep(2)
        shot("land-5-keyboard")
        kb.terminate()
        XCUIDevice.shared.orientation = .portrait
    }

    func testEnglish() throws { try run("en") }
    func testSpanish() throws { try run("es") }
}
