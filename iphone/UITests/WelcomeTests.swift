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
    let method = app.descendants(matching: .any).matching(
      NSPredicate(
        format: "identifier == %@ OR identifier BEGINSWITH %@",
        "clerk.auth.start.identifier", "clerk.auth.socialProvider."
      )
    ).firstMatch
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

  func testCreateMatchesOriginalStepOrder() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["EIDOLA_REFERENCE_SCENE"] = "create"
    app.launch()
    XCTAssertTrue(app.staticTexts["What did you spot?"].waitForExistence(timeout: 20))
    capture("Create - camera and gallery")
    app.buttons["Gallery"].firstMatch.tap()
    let photo = app.images.matching(
      NSPredicate(format: "identifier == %@ OR label BEGINSWITH %@", "PXGGridLayout-Info", "Photo,")
    ).firstMatch
    let cell = app.collectionViews.cells.firstMatch
    if photo.waitForExistence(timeout: 4) {
      let center = CGVector(
        dx: photo.frame.midX / app.frame.width, dy: photo.frame.midY / app.frame.height)
      app.coordinate(withNormalizedOffset: center).tap()
    } else if cell.waitForExistence(timeout: 8) {
      cell.tap()
    } else {
      let picker = XCUIApplication(bundleIdentifier: "com.apple.mobileslideshow.photospicker")
      let tile = picker.collectionViews.cells.firstMatch
      XCTAssertTrue(tile.waitForExistence(timeout: 10), app.debugDescription)
      tile.tap()
    }
    XCTAssertTrue(
      app.navigationBars["Position your image"].waitForExistence(timeout: 20), app.debugDescription)
    capture("Create - position")
    app.buttons["Next"].tap()
    XCTAssertTrue(app.navigationBars["Draw what you see"].exists)
    capture("Create - drawing")
    app.buttons["Next"].tap()
    XCTAssertTrue(app.navigationBars["Post Details"].exists)
    capture("Create - details")
    app.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(app.navigationBars["Draw what you see"].exists)
  }

  func testExploreMapAndPhotoGrid() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["EIDOLA_REFERENCE_SCENE"] = "explore"
    app.launch()
    XCTAssertTrue(app.maps.firstMatch.waitForExistence(timeout: 45), app.debugDescription)
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let allow = springboard.buttons["Allow While Using App"]
    if allow.waitForExistence(timeout: 5) { allow.tap() }
    let marker = app.maps.descendants(matching: .any).matching(
      NSPredicate(format: "label BEGINSWITH %@ OR identifier BEGINSWITH %@", "Discovery by @", "eidola.marker.")
    ).firstMatch
    XCTAssertTrue(marker.waitForExistence(timeout: 30), app.debugDescription)
    capture("Explore - photo map")
    let center = CGVector(
      dx: marker.frame.midX / app.frame.width, dy: marker.frame.midY / app.frame.height)
    app.coordinate(withNormalizedOffset: center).tap()
    XCTAssertTrue(app.buttons["Close preview"].waitForExistence(timeout: 10), app.debugDescription)
    capture("Explore - discovery preview")
    app.buttons["Close preview"].tap()
    app.segmentedControls.buttons.element(boundBy: 1).tap()
    XCTAssertTrue(app.scrollViews.firstMatch.waitForExistence(timeout: 8))
    capture("Explore - photo grid")
  }

  private func capture(_ name: String) {
    let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    image.name = name
    image.lifetime = .keepAlways
    add(image)
  }
}
