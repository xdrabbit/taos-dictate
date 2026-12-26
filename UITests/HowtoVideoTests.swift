import XCTest

/// Footage for the YouTube tutorials: drives the real app, signed in as App Review's demo
/// account, against the real server, with recorded speech in place of the microphone (DemoMic).
/// Run by scripts/howto-video/record.sh, one test per scene; skipped without HOWTO_DIR.
final class HowtoVideoTests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var es: Bool { env["HOWTO_LANG"] == "es" }
    private var lang: String { es ? "es" : "en" }
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(env["HOWTO_DIR"] == nil, "only for recording")
    }

    // MARK: Helpers

    /// Notes when something happened, for the edit: "<name> <unix time>" lines.
    private func mark(_ name: String) {
        let url = URL(fileURLWithPath: env["HOWTO_DIR"]! + "/raw/\(lang)-\(env["HOWTO_SCENE"]!).marks")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try! (old + "\(name) \(Date().timeIntervalSince1970)\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// The next recording hears this. Returns how long it lasts.
    @discardableResult private func voice(_ scene: String) -> TimeInterval {
        let d = try! Data(contentsOf: URL(fileURLWithPath: env["HOWTO_DIR"]! + "/audio/\(lang)-\(scene).pcm"))
        try! d.write(to: URL(fileURLWithPath: env["HOWTO_GROUP"]! + "/demo.pcm"))
        return Double(d.count) / 32_000
    }

    /// Copies in when the voice really started.
    private func markVoice() {
        let s = try! String(contentsOfFile: env["HOWTO_GROUP"]! + "/demo.started", encoding: .utf8)
        let url = URL(fileURLWithPath: env["HOWTO_DIR"]! + "/raw/\(lang)-\(env["HOWTO_SCENE"]!).marks")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try! (old + "voice \(s)\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func pause(_ s: Double) { Thread.sleep(forTimeInterval: s) }

    private func launch(_ args: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(lang))", "-AppleLocale", es ? "es_MX" : "en_US",
                               "-taos.live.saveOnline", "NO"] + args
        app.launch()
        return app
    }

    private func button(_ app: XCUIApplication, _ en: String, _ esp: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", es ? esp : en)).firstMatch
    }

    private func tab(_ app: XCUIApplication, _ i: Int) { app.tabBars.buttons.element(boundBy: i).tap() }

    private func wait(_ e: XCUIElement, _ t: TimeInterval = 30, _ why: String = "") {
        XCTAssertTrue(e.waitForExistence(timeout: t), "\(why) \(e)")
    }

    private func pick(_ app: XCUIApplication, menuStarting en: String, _ esp: String, option: String) {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", es ? esp : en)).firstMatch.tap()
        pause(1)
        let o = app.buttons.matching(NSPredicate(format: "label == %@", option)).allElementsBoundByIndex.last!
        o.tap()
    }

    // MARK: Once per simulator

    /// Signs in, agrees, allows the mic.
    func testSetup() {
        let app = launch()
        let email = app.textFields.firstMatch
        if email.waitForExistence(timeout: 6), app.tabBars.count == 0 {
            email.tap(); email.typeText("appreview@taoslite.com")
            button(app, "Send code", "Enviar código").tap()
            let secure = app.secureTextFields.firstMatch
            wait(secure, 5); secure.tap(); secure.typeText(env["TAOS_REVIEW_PASSWORD"] ?? "")
            button(app, "Sign in", "Entrar").tap()
        }
        let agree = button(app, "I agree, continue", "Acepto, continuar")
        if agree.waitForExistence(timeout: 10) { agree.tap() }
        wait(app.tabBars.firstMatch, 15, "signed in")
    }

    // MARK: Scenes

    func testSpeak() {
        let t = voice("speak")
        let app = launch(["-screenshotSource", lang])
        tab(app, 0); pause(1)
        button(app, "Casual", "Informal").tap(); pause(2)
        mark("open")
        pause(5)
        button(app, "Start recording", "Empezar a grabar").tap(); mark("mic")
        pause(1); markVoice()
        pause(t)
        button(app, "Stop recording", "Dejar de grabar").tap(); mark("stop")
        let copy = button(app, "Copy", "Copiar")
        wait(copy); mark("result")
        pause(1); app.swipeUp(); mark("scrolled")
        pause(9)
        copy.tap(); mark("copy"); pause(3)
        app.swipeDown(); pause(1.5); mark("change")
        button(app, "Formal", "Formal").tap(); mark("formal")
        pause(6); app.swipeUp(); mark("formal-shown"); pause(7)
        app.swipeDown(); pause(1)
        mark("output")
        pick(app, menuStarting: "Output", "Resultado", option: es ? "Inglés" : "Spanish")
        mark("picked"); pause(6)
        app.swipeUp(); mark("translated"); pause(9)
        mark("end")
    }

    func testLive() {
        let t = voice("live")
        let app = launch(); tab(app, 1); pause(1); mark("open"); pause(6)
        button(app, "Start listening", "Empezar a escuchar").tap(); mark("mic")
        pause(1); markVoice(); pause(t + 2)
        button(app, "Stop and keep notes", "Detener y guardar notas").tap(); mark("stop")
        wait(button(app, "Copy", "Copiar"), 40, "the note"); mark("note"); pause(10); mark("end")
    }

    func testNotebooks() {
        let t = voice("list")
        let app = launch(); tab(app, 2); pause(1); mark("open"); pause(5)
        app.staticTexts[es ? "Mercado" : "Groceries"].firstMatch.tap(); pause(1); mark("notebook"); pause(3)
        button(app, "Talk a note", "Dictar una nota").tap(); mark("mic")
        pause(1); markVoice(); pause(t)
        button(app, "Talk a note", "Dictar una nota").tap(); mark("stop")
        wait(button(app, "Copy", "Copiar"), 40, "the list"); mark("list"); pause(4)
        tick(app, 0); mark("tick1"); pause(1.2)
        tick(app, 1); mark("tick2"); pause(6); mark("end")
    }

    /// Taps the circle of a checklist row.
    private func tick(_ app: XCUIApplication, _ i: Int) {
        app.cells.element(boundBy: i).coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5)).tap()
    }

    func testDecoder() {
        UIPasteboard.general.string = es
            ? "hey luz so abt sat idk if we can make it bc my sis works late but prob yes lmk what time n if i shld bring smth"
            : "ola sam q tal oye el sabado no c si llegamos xq mi hermana trabaja hasta tarde pero yo creo q si. avisame a q hora es y si llevo algo"
        let app = launch(); tab(app, 3); pause(1); mark("open"); pause(4)
        let paste = app.buttons.matching(NSPredicate(format: "label IN {'Paste', 'Pegar'}")).firstMatch
        paste.tap(); mark("paste"); pause(4)
        app.buttons.matching(NSPredicate(format: "label IN {'Decode', 'Descifrar'}")).allElementsBoundByIndex
            .filter { $0.isHittable }.max { $0.frame.width < $1.frame.width }!.tap(); mark("decode")
        wait(app.staticTexts[es ? "Traducción" : "Translation"], 40, "decoded"); mark("result"); pause(2)
        app.swipeUp(velocity: 500); mark("scroll1"); pause(8)
        app.swipeUp(velocity: 500); mark("scroll2"); pause(6); mark("end")
    }

    func testWords() {
        let app = launch(); tab(app, 4); pause(1); mark("open"); pause(4)
        app.staticTexts[es ? "Nuestras palabras" : "Our words"].firstMatch.tap(); pause(1); mark("words"); pause(1)
        let f = app.textFields.firstMatch
        wait(f, 5); if !app.keyboards.firstMatch.exists { f.tap() }
        f.typeText("Lu"); pause(1); button(app, "Add", "Agregar").tap(); mark("added"); pause(3)
        app.navigationBars.buttons.firstMatch.tap(); pause(1)
        mark("dialect")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", es ? "Variante" : "Dialect")).element(boundBy: 1).tap(); pause(1.5)
        mark("dialects"); pause(1)
        app.buttons[es ? "Estados Unidos" : "Mexico"].firstMatch.tap(); mark("chosen"); pause(3)
        app.swipeUp(); mark("notes"); pause(6); mark("end")
    }

    /// Settings › General › Keyboard › Keyboards › Add New Keyboard › TAOS › Allow Full Access.
    func testKeyboardSetup() {
        let p = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        p.terminate(); p.launch()
        /// A row (not the page title) whose label starts so; scrolls down to it.
        func go(_ en: String, _ esp: String) {
            let q = p.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", es ? esp : en))
            for _ in 0..<12 {
                if let e = q.allElementsBoundByIndex.first(where: { $0.frame.minY > 130 && $0.frame.maxY < 880 && $0.isHittable }) {
                    pause(0.6); e.tap(); pause(1.4); return
                }
                pause(0.5); if q.count == 0 || q.firstMatch.frame.maxY >= 880 { p.swipeUp(velocity: 600) }
            }
            print("[look-prefs]", p.debugDescription); XCTFail("no row \(en)")
        }
        mark("open")
        go("General", "General")
        go("Keyboard", "Teclado"); mark("keyboard")
        go("Keyboards", "Teclados"); mark("keyboards")
        go("Add New Keyboard", "Agregar"); mark("add")
        go("TAOS", "TAOS"); mark("added")
        go("TAOS", "TAOS"); mark("taos")
        wait(p.switches.firstMatch, 5); print("[look-prefs]", p.debugDescription)
        let sw = p.switches.element(boundBy: p.switches.count - 1); sw.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap(); pause(1.5); mark("asked")
        for a in [p, springboard] {
            let allow = a.buttons.matching(NSPredicate(format: "label IN {'Allow', 'Permitir'}")).firstMatch
            if allow.waitForExistence(timeout: 2) { allow.tap(); break }
        }
        mark("allowed"); pause(3); mark("end")
    }

    func testKeyboard() {
        let t = voice("keyboard")
        let app = launch(); tab(app, 0); pause(1)
        button(app, "Casual", "Informal").tap(); pause(2)
        let sms = XCUIApplication(bundleIdentifier: "com.apple.MobileSMS")
        sms.launch(); pause(2)
        if sms.cells.firstMatch.exists { sms.cells.firstMatch.tap() }
        let field = sms.textFields["messageBodyField"]
        wait(field, 10); if !sms.keyboards.firstMatch.exists { field.tap() }; pause(2)
        /// Apple's own first-time keyboard tips.
        func tips() {
            let go = sms.buttons.matching(NSPredicate(format: "label IN {'Continue', 'Continuar'}")).firstMatch
            if go.waitForExistence(timeout: 1) { go.tap(); pause(1) }
        }
        let globe = sms.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 41, dy: 922))
        let mic = button(sms, "Start recording", "Empezar a grabar")
        /// Holds the globe and picks a keyboard from Apple's list.
        func choose(_ name: String) {
            globe.press(forDuration: 1.2); pause(1.2)
            let q = NSPredicate(format: "label BEGINSWITH %@", name)
            for a in [sms, springboard] {
                let rows = a.descendants(matching: .any).matching(q).allElementsBoundByIndex.filter { $0.isHittable && $0.frame.minY > 400 }
                if let r = rows.last { r.tap(); pause(1); return }
            }
            print("[look-menu]", sms.debugDescription, springboard.debugDescription); XCTFail("no \(name) in the keyboard list")
        }
        tips()
        let old = button(sms, "Discard unfinished dictation", "Descartar dictado sin terminar")   // words left from a failed take
        if old.exists { old.tap(); pause(1) }
        if mic.exists { choose(es ? "Español" : "English"); tips() }
        mark("open"); pause(4); mark("globe")
        choose("TAOS"); tips()
        wait(mic, 5, "TAOS keyboard"); mark("taos"); pause(4)
        mic.tap(); mark("mic"); pause(1); markVoice(); pause(t)
        let stop = button(sms, "Stop recording", "Dejar de grabar")
        stop.tap(); mark("stop")
        let was = field.value as? String
        for _ in 0..<60 where (field.value as? String) == was { pause(0.25) }
        XCTAssertNotEqual(field.value as? String, was, "words in the message"); mark("landed")
        print("[look-text]", field.value ?? ""); pause(9); mark("end")
    }
}
