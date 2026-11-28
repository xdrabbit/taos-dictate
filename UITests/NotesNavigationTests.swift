import XCTest

/// One tap must move exactly one screen. Needs at least one Live note in the
/// simulator's data container (seed it before running).
final class NotesNavigationTests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiPreview"]
        app.launch()
        return app
    }

    private func report(_ app: XCUIApplication, _ step: String) {
        let bars = app.navigationBars.allElementsBoundByIndex.map { $0.identifier }
        let backs = app.navigationBars.buttons.allElementsBoundByIndex.map { $0.label }
        print("[nav] \(step): bars=\(bars) buttons=\(backs)")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = step
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testNotebooksLiveRowOpensListOnly() {
        let app = launch()
        app.tabBars.buttons.element(boundBy: 2).tap()   // Notebooks
        sleep(1)
        report(app, "1-notebooks")
        app.staticTexts["Live"].firstMatch.tap()
        sleep(2)
        report(app, "2-after-tap-live")
        XCTAssertTrue(app.navigationBars["Notes"].exists, "Tapping Live should land on the Notes list")
        if app.navigationBars.buttons.firstMatch.exists { app.navigationBars.buttons.firstMatch.tap() }
        sleep(1)
        report(app, "3-after-one-back")
        XCTAssertTrue(app.navigationBars["Notebooks"].exists, "One back should return to Notebooks")
    }

    func testLiveTabNotesButton() {
        let app = launch()
        app.tabBars.buttons.element(boundBy: 1).tap()   // Live
        sleep(1)
        app.navigationBars.buttons["Notes"].firstMatch.tap()
        sleep(2)
        report(app, "live-tab-after-notes")
        XCTAssertTrue(app.navigationBars["Notes"].exists)
    }

    func testOpenNoteFromListThenBack() {
        let app = launch()
        app.tabBars.buttons.element(boundBy: 2).tap()
        sleep(1)
        app.staticTexts["Live"].firstMatch.tap()
        sleep(2)
        app.staticTexts["Sample 1"].firstMatch.tap()
        sleep(2)
        report(app, "note-opened")
        XCTAssertTrue(app.navigationBars["Sample 1"].exists, "Should be on the note")
        app.navigationBars.buttons.firstMatch.tap()
        sleep(1)
        report(app, "note-back-once")
        XCTAssertTrue(app.navigationBars["Notes"].exists, "One back should return to the list")
    }

    func testLiveTabLastNoteLink() {
        let app = launch()
        app.tabBars.buttons.element(boundBy: 1).tap()
        sleep(1)
        app.staticTexts["Sample 2"].firstMatch.tap()
        sleep(2)
        report(app, "last-note-opened")
        XCTAssertTrue(app.navigationBars["Sample 2"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        sleep(1)
        report(app, "last-note-back-once")
        XCTAssertTrue(app.navigationBars["Live"].exists)
    }

    /// Tom's exact path on his phone, with his real note.
    func testRealNoteFromNotebooks() {
        let app = launch()
        app.tabBars.buttons.element(boundBy: 2).tap()
        sleep(1)
        app.staticTexts["Live"].firstMatch.tap()
        sleep(2)
        report(app, "real-1-list")
        app.staticTexts["Competition Status and Encouragement"].firstMatch.tap()
        sleep(3)
        report(app, "real-2-after-tap-note")
        XCTAssertTrue(app.navigationBars["Competition Status and Encouragement"].exists, "Should stay on the note")
    }
}
