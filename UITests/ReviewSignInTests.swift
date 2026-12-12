import XCTest

/// App Review's demo account: the email skips the code and asks for a password,
/// and the password signs in for real. The password comes from the environment
/// (TAOS_REVIEW_PASSWORD, passed as TEST_RUNNER_TAOS_REVIEW_PASSWORD to xcodebuild),
/// never from the repo; without it the test is skipped.
final class ReviewSignInTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testReviewerSignsInWithPassword() throws {
        let password = try XCTUnwrap(
            ProcessInfo.processInfo.environment["TAOS_REVIEW_PASSWORD"].flatMap { $0.isEmpty ? nil : $0 },
            "set TEST_RUNNER_TAOS_REVIEW_PASSWORD to run this test")

        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)"]
        app.launch()

        let email = app.textFields["Email"]
        XCTAssertTrue(email.waitForExistence(timeout: 10), "starts signed out, on the sign-in screen")
        email.tap()
        email.typeText("appreview@taoslite.com")
        app.buttons["Send code"].tap()

        let field = app.secureTextFields["Password"]
        XCTAssertTrue(field.waitForExistence(timeout: 3), "asks for a password, not a code")
        XCTAssertFalse(app.textFields["123456"].exists)
        shot(app, "review-password")
        field.tap()
        field.typeText(password)
        app.buttons["Sign in"].tap()

        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20)
                      || app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'agree' OR label CONTAINS[c] 'continue'")).firstMatch.waitForExistence(timeout: 1),
                      "signed in")
        shot(app, "review-signed-in")
    }
}
