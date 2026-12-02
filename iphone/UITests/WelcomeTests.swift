import XCTest

final class WelcomeTests: XCTestCase {
    func testSignInPresentsAccountFormAndCanBeReopened() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let signIn = app.buttons["welcome.signIn"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 60))
        XCTAssertTrue(app.staticTexts["Welcome to Eidola"].exists)
        capture("Welcome")
        let method = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR identifier BEGINSWITH %@",
            "clerk.auth.start.identifier", "clerk.auth.socialProvider."
        )).firstMatch
        signIn.tap()
        let ready = method.waitForExistence(timeout: 45)
        capture("Account screen after opening")
        XCTAssertTrue(ready, app.debugDescription)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        capture("Sign In")
        app.buttons["clerk.dismissButton"].tap()
        XCTAssertTrue(signIn.waitForExistence(timeout: 5))
        signIn.tap()
        XCTAssertTrue(method.waitForExistence(timeout: 10))
    }

    private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
}
