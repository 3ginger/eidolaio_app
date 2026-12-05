import CoreLocation
import UIKit
import XCTest

final class WelcomeTests: XCTestCase {
  func testSignInPresentsAccountFormAndCanBeReopened() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launch()
    let signIn = app.buttons["welcome.signIn"]
    XCTAssertTrue(signIn.waitForExistence(timeout: 60))
    XCTAssertTrue(app.staticTexts["What do you see?"].exists)
    capture("Welcome")
    app.buttons["Reveal tracing"].tap()
    XCTAssertTrue(app.buttons["View original"].exists)
    capture("Welcome - tracing")
    app.buttons["View original"].tap()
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
    selectLibraryPhoto(in: app)
    capture("Create - position")
    app.buttons["Next"].tap()
    XCTAssertTrue(app.navigationBars["Draw what you see"].exists)
    capture("Create - drawing")
    app.buttons["Next"].tap()
    XCTAssertTrue(app.navigationBars["Post Details"].exists)
    capture("Create - details")
    let addLocation = app.buttons["Add location"]
    for _ in 0..<4 where !addLocation.isHittable { app.swipeUp() }
    addLocation.tap()
    let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
    if allow.waitForExistence(timeout: 5) { allow.tap() }
    // The simulator is at 51.4319, -0.1031. A hardcoded city or an empty selection fails here.
    let fix = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "51.4319")).firstMatch
    XCTAssertTrue(fix.waitForExistence(timeout: 20), app.debugDescription)
    XCTAssertTrue(app.buttons["Done"].isEnabled)
    capture("Create - current location")
    app.buttons["Done"].tap()
    app.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(app.navigationBars["Draw what you see"].exists)
  }

  func testPhotoPlacementSurvivesBackFromDrawing() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["EIDOLA_REFERENCE_SCENE"] = "create"
    app.launch()
    selectLibraryPhoto(in: app)
    let canvas = app.descendants(matching: .any)["crop.canvas"]
    XCTAssertTrue(canvas.waitForExistence(timeout: 10))
    let initial = try XCTUnwrap(canvas.value as? String)
    canvas.pinch(withScale: 1.6, velocity: 1)
    let zoomed = try XCTUnwrap(canvas.value as? String)
    XCTAssertFalse(zoomed.contains("Zoom 100%,"))
    canvas.rotate(.pi / 5, withVelocity: 1)
    let rotated = try XCTUnwrap(canvas.value as? String)
    XCTAssertFalse(rotated.contains("rotation 0°,"))
    let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.49, dy: 0.49))
    start.press(forDuration: 0.15, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.64, dy: 0.60)))
    let positioned = try XCTUnwrap(canvas.value as? String)
    XCTAssertNotEqual(positioned, rotated)
    for _ in 0..<2 {
      app.buttons["Next"].tap()
      XCTAssertTrue(app.navigationBars["Draw what you see"].waitForExistence(timeout: 10))
      app.buttons["Back"].firstMatch.tap()
      XCTAssertTrue(canvas.waitForExistence(timeout: 10))
      XCTAssertEqual(canvas.value as? String, positioned)
    }
    app.buttons["Reset"].tap()
    XCTAssertEqual(canvas.value as? String, initial)
  }

  func testCreateClosesBackToFeedAndCanReopen() {
    let app = XCUIApplication()
    app.launchEnvironment["EIDOLA_REFERENCE_SCENE"] = "home"
    app.launch()
    let create = app.buttons["Create"]
    XCTAssertTrue(create.waitForExistence(timeout: 20))
    create.tap()
    XCTAssertTrue(app.buttons["Camera"].waitForExistence(timeout: 10))
    app.buttons["Close"].tap()
    XCTAssertTrue(app.buttons["Feed"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.buttons["Feed"].isSelected)
    let likes = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Likes:")).firstMatch
    XCTAssertTrue(likes.waitForExistence(timeout: 25), app.debugDescription)
    XCTAssertTrue(app.buttons["More discovery actions"].firstMatch.exists)
    XCTAssertFalse(app.buttons["Disclose AI use"].firstMatch.isHittable)
    capture("Feed - actions and navigation")
    create.tap()
    XCTAssertTrue(app.buttons["Gallery"].waitForExistence(timeout: 10))
  }

  func testExploreOpensAtNeighborhoodScaleInNewYork() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["EIDOLA_REFERENCE_SCENE"] = "home"
    let newYork = CLLocation(latitude: 40.7215, longitude: -74.0015)
    XCUIDevice.shared.location = XCUILocation(location: newYork)
    defer { XCUIDevice.shared.location = nil }
    app.launch()
    app.buttons["Explore"].tap()
    let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
    if allow.waitForExistence(timeout: 2) { allow.tap() }

    let recenter = app.buttons["explore.recenter"]
    // Read MapKit's rendered viewport, independently of the requested camera and the pins API.
    let nearby = NSPredicate { _, _ in
      guard let value = recenter.value as? String else { return false }
      let numbers = value.split { !($0.isNumber || $0 == "." || $0 == "-") }.compactMap { Double($0) }
      guard numbers.count == 3 else { return false }
      let center = CLLocation(latitude: numbers[0], longitude: numbers[1])
      return center.distance(from: newYork) < 500 && numbers[2] > 0 && numbers[2] < 5
    }
    XCTAssertTrue(recenter.waitForExistence(timeout: 10))
    XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: nearby, object: recenter)],
                                 timeout: 5), .completed)
    capture("Explore - New York neighborhood")
    app.maps.firstMatch.swipeLeft()
    app.buttons["Feed"].tap()
    app.buttons["Explore"].tap()
    XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: nearby, object: recenter)],
                                 timeout: 5), .completed)
  }

  func testExploreMapAndPhotoGrid() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["EIDOLA_REFERENCE_SCENE"] = "explore"
    app.launch()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let allow = springboard.buttons["Allow While Using App"]
    if allow.waitForExistence(timeout: 5) { allow.tap() }
    XCTAssertTrue(app.maps.firstMatch.waitForExistence(timeout: 15), app.debugDescription)
    let marker = app.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH %@", "eidola.marker.")
    ).firstMatch
    XCTAssertTrue(marker.waitForExistence(timeout: 30), app.debugDescription)
    capture("Explore - photo map")
    let center = CGVector(
      dx: marker.frame.midX / app.frame.width, dy: marker.frame.midY / app.frame.height)
    app.coordinate(withNormalizedOffset: center).tap()
    XCTAssertTrue(app.buttons["Close preview"].waitForExistence(timeout: 10), app.debugDescription)
    let discovery = app.buttons["eidola.openDiscovery"]
    let photoReady = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "value == %@", "Photo loaded"), object: discovery)
    XCTAssertEqual(XCTWaiter.wait(for: [photoReady], timeout: 30), .completed)
    capture("Explore - discovery preview")
    discovery.tap()
    let comments = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Comments ("))
      .firstMatch
    XCTAssertTrue(comments.waitForExistence(timeout: 25))
    capture("Discovery - detail")
    if !comments.isHittable { app.swipeUp() }
    comments.tap()
    XCTAssertTrue(app.navigationBars["Comments"].waitForExistence(timeout: 10))
    capture("Discovery - comments")
    app.navigationBars.buttons.element(boundBy: 0).tap()
    app.navigationBars.buttons.element(boundBy: 0).tap()
    if app.buttons["Close preview"].exists { app.buttons["Close preview"].tap() }
    app.buttons["Photos"].tap()
    XCTAssertTrue(app.scrollViews.firstMatch.waitForExistence(timeout: 8))
    let tiles = app.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH %@", "eidola.grid."))
    XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 10))
    let ready = XCTNSPredicateExpectation(
      predicate: NSPredicate { _, _ in
        let viewport = app.scrollViews.firstMatch.frame
        let visible = tiles.allElementsBoundByIndex.filter { tile in
          let frame = tile.frame
          return !frame.isEmpty && viewport.contains(CGPoint(x: frame.midX, y: frame.midY))
        }
        return !visible.isEmpty && visible.allSatisfy { $0.value as? String == "Photo loaded" }
      }, object: app)
    XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 40), .completed)
    capture("Explore - photo grid")
  }

  func testPhotoLoadingKeepsFeedAndDiscoveryLayout() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["EIDOLA_REFERENCE_SCENE"] = "home"
    app.launchEnvironment["EIDOLA_TEST_SLOW_PHOTOS"] = "1"
    app.launch()

    func verifySlot(below anchor: XCUIElement, screenshot: String) -> XCUIElement {
      let elements = app.descendants(matching: .any)
      let loading = elements.matching(NSPredicate(format: "identifier BEGINSWITH %@", "discovery.photo.loading.")).firstMatch
      XCTAssertTrue(loading.waitForExistence(timeout: 25), app.debugDescription)
      let loadedID = loading.identifier.replacingOccurrences(of: "discovery.photo.loading.", with: "discovery.photo.loaded.")
      let loaded = elements.matching(identifier: loadedID).firstMatch
      let slot = loading.frame
      XCTAssertGreaterThan(slot.width, 200)
      // List separators and accessibility bounds can differ by a few points.
      XCTAssertEqual(slot.height / slot.width, 1, accuracy: 0.01)
      XCTAssertTrue(anchor.exists, app.debugDescription)
      let before = anchor.frame.minY
      capture(screenshot)
      XCTAssertTrue(loaded.waitForExistence(timeout: 45), app.debugDescription)
      XCTAssertEqual(loaded.frame.minY, slot.minY, accuracy: 3)
      XCTAssertEqual(loaded.frame.height, slot.height, accuracy: 3)
      XCTAssertEqual(anchor.frame.minY, before, accuracy: 1)
      return loaded
    }

    let likes = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Likes:")).firstMatch
    let feedPhoto = verifySlot(below: likes, screenshot: "Feed - photo loading")
    let showDrawing = app.buttons["Show drawing"].firstMatch
    if showDrawing.exists && showDrawing.isHittable {
      let before = likes.frame.minY
      showDrawing.tap()
      XCTAssertTrue(app.buttons["Show original"].firstMatch.waitForExistence(timeout: 5))
      XCTAssertTrue(feedPhoto.waitForExistence(timeout: 45))
      XCTAssertEqual(likes.frame.minY, before, accuracy: 1)
    }
    // The home tab retains its feed, which can contain the same asset as this detail.
    app.terminate()
    app.launchEnvironment["EIDOLA_REFERENCE_SCENE"] = "challenges"
    app.launch()
    let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "eidola.challenge.")).firstMatch
    XCTAssertTrue(card.waitForExistence(timeout: 25))
    card.tap()
    _ = verifySlot(below: app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Comments (")).firstMatch,
               screenshot: "Discovery - photo loading")
  }

  func testOwnerCanToggleDrawingWithoutExposingTheBackgroundOrJoining() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    func swatch(_ color: UIColor) -> String {
      let bounds = CGRect(x: 0, y: 0, width: 40, height: 40)
      let image = UIGraphicsImageRenderer(bounds: bounds).pngData { ctx in
        color.setFill()
        ctx.fill(bounds)
      }
      return "data:image/png;base64," + image.base64EncodedString()
    }
    let post: [String: Any] = ["id": 72, "imageUrl": swatch(.red), "userDrawing": ["dataUrl": swatch(.blue)],
      "title": "My discovery", "isChallenge": true, "isOwner": true, "user": ["username": "author"]]
    let routes: [String: Any] = ["GET /api/feed/explore": ["posts": [post], "hasMore": false],
      "GET /api/posts/72": post, "GET /api/notifications/count": ["count": 0]]
    app.launchEnvironment["EIDOLA_UI_RESPONSES"] = String(decoding: try JSONSerialization.data(withJSONObject: routes), as: UTF8.self)
    app.launchEnvironment["EIDOLA_REFERENCE_SCENE"] = "home"
    app.launchEnvironment["EIDOLA_TEST_SLOW_PHOTOS"] = "1"
    app.launch()
    let original = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "discovery.photo.loaded.")).firstMatch
    XCTAssertTrue(original.waitForExistence(timeout: 20))
    let frame = original.frame
    func checkPixel(blue: Bool, line: UInt = #line) throws {
      let screen = try XCTUnwrap(app.screenshot().image.cgImage)
      let scale = CGFloat(screen.width) / app.frame.width
      let box = CGRect(x: (frame.minX + frame.width / 4) * scale, y: (frame.minY + frame.height / 4) * scale, width: 1, height: 1)
      let sample = try XCTUnwrap(screen.cropping(to: box.integral))
      var rgba = [UInt8](repeating: 0, count: 4)
      try rgba.withUnsafeMutableBytes { buffer in
        let flags = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
          bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: flags))
        ctx.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
      }
      XCTAssertGreaterThan(rgba[blue ? 2 : 0], 180, "Unexpected pixel: \(rgba)", line: line)
      XCTAssertLessThan(rgba[blue ? 0 : 2], 100, "Unexpected pixel: \(rgba)", line: line)
    }
    let join = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Challenge ·")).firstMatch
    XCTAssertFalse(join.exists)
    try checkPixel(blue: false)
    app.buttons["Show drawing"].tap()
    try checkPixel(blue: false) // The drawing is still loading. The original must be visible.
    let drawing = app.descendants(matching: .any)["discovery.drawing.loaded"].firstMatch
    XCTAssertTrue(drawing.waitForExistence(timeout: 20))
    try checkPixel(blue: true)
    for _ in 0..<3 {
      app.buttons["Show original"].tap()
      try checkPixel(blue: false)
      app.buttons["Show drawing"].tap()
      try checkPixel(blue: true)
    }
    app.buttons["My discovery"].tap()
    XCTAssertTrue(app.navigationBars["Discovery"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.buttons["More discovery actions"].firstMatch.exists)
    XCTAssertFalse(join.exists)
  }

  func testDiscoveryReportClearsTabBar() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["EIDOLA_REFERENCE_SCENE"] = "home"
    app.launch()
    app.buttons["Challenges"].tap()
    let createTab = app.buttons["Create"]
    let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "eidola.challenge.")).firstMatch
    XCTAssertTrue(card.waitForExistence(timeout: 30))
    card.tap()
    let more = app.buttons["More discovery actions"].firstMatch
    XCTAssertTrue(more.waitForExistence(timeout: 20))
    let actions = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Discovery actions")).firstMatch
    for _ in 0..<4 where !actions.isHittable { app.swipeUp() }
    XCTAssertTrue(actions.isHittable)
    XCTAssertGreaterThanOrEqual(actions.frame.height, 44)
    XCTAssertLessThanOrEqual(actions.frame.maxY, createTab.frame.minY)
    capture("Discovery - bottom action")
    actions.tap()
    let report = app.buttons["Report discovery"]
    XCTAssertTrue(report.waitForExistence(timeout: 8))
    XCTAssertTrue(report.isHittable)
    report.tap()
    XCTAssertTrue(app.navigationBars["Report discovery"].waitForExistence(timeout: 5))
  }

  func testChallengeOpensOriginalPhotoAndDrawingStudio() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["EIDOLA_REFERENCE_SCENE"] = "challenges"
    app.launch()
    let drawingFilter = app.buttons["Drawing"]
    XCTAssertTrue(drawingFilter.waitForExistence(timeout: 20))
    drawingFilter.tap()
    let card = app.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH %@", "eidola.challenge.")
    ).firstMatch
    XCTAssertTrue(card.waitForExistence(timeout: 30))
    let thumbnail = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Photo loaded"), object: card)
    XCTAssertEqual(XCTWaiter.wait(for: [thumbnail], timeout: 30), .completed)
    capture("Challenges - discoveries")
    card.tap()
    let challenge = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Challenge ·"))
      .firstMatch
    XCTAssertTrue(app.navigationBars["Challenges"].waitForNonExistence(timeout: 10))
    for _ in 0..<4 where !challenge.isHittable { app.swipeUp() }
    XCTAssertTrue(challenge.isHittable)
    challenge.tap()
    let begin = app.buttons["Draw your answer"]
    XCTAssertTrue(begin.waitForExistence(timeout: 10))
    capture("Challenge - invitation")
    begin.tap()
    XCTAssertTrue(app.navigationBars["Drawing challenge"].waitForExistence(timeout: 15))
    XCTAssertTrue(app.buttons["Submit drawing"].waitForExistence(timeout: 30))
    capture("Challenge - drawing")
  }

  func testAuthorConfiguresTemporaryTextChallenge() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["EIDOLA_REFERENCE_SCENE"] = "home"
    app.launchEnvironment["EIDOLA_UI_RESPONSES"] = #"{"GET /api/feed/explore":{"posts":[],"hasMore":false},"GET /api/notifications/count":{"count":0},"GET /api/user/tags/all":[]}"#
    app.launch()
    app.buttons["Create"].tap()
    selectLibraryPhoto(in: app)
    app.buttons["Next"].tap()
    app.buttons["Next"].tap()
    XCTAssertFalse(app.buttons["Challenge"].exists)
    app.buttons["Temporary"].tap()
    XCTAssertFalse(app.buttons["Expires in"].exists)
    XCTAssertTrue(app.buttons["Add location"].exists)
    let mode = app.switches["Make it a challenge"]
    if !mode.isHittable { app.swipeUp() }
    mode.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    let textOption = app.buttons["Text"]
    if !textOption.isHittable { app.swipeUp() }
    textOption.tap()
    if !app.buttons["Persistent"].isHittable { app.swipeDown() }
    app.buttons["Persistent"].tap()
    XCTAssertEqual(mode.value as? String, "1")
    XCTAssertTrue(app.buttons["Text"].isSelected)
    app.buttons["Temporary"].tap()
    XCTAssertEqual(mode.value as? String, "1")
    XCTAssertFalse(app.buttons["Share"].isEnabled)
    let caption = app.descendants(matching: .any)["composer.caption"].firstMatch
    if !caption.isHittable { app.swipeDown() }
    caption.tap()
    caption.typeText("Two pipes")
    XCTAssertTrue(app.buttons["Share"].isEnabled)
    capture("Create - temporary text challenge")
    app.buttons["Close"].tap()
    app.buttons["Save draft"].tap()
    let create = app.buttons["Create"]
    XCTAssertTrue(create.waitForExistence(timeout: 8))
    create.tap()
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Continue editing")).firstMatch.tap()
    XCTAssertEqual(caption.value as? String, "Two pipes")
    if !mode.isHittable { app.swipeUp() }
    XCTAssertEqual(mode.value as? String, "1")
    XCTAssertTrue(app.buttons["Text"].isSelected)
    app.buttons["Close"].tap()
    app.buttons["Discard"].tap()
  }

  func testNewChallengeStartsWithIndependentSightingKind() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchEnvironment["EIDOLA_REFERENCE_SCENE"] = "challenges"
    app.launchEnvironment["EIDOLA_UI_RESPONSES"] = #"{"GET /api/challenges":{"challenges":[],"hasMore":false},"GET /api/user/tags/all":[]}"#
    app.launch()
    app.buttons["New challenge"].tap()
    selectLibraryPhoto(in: app)
    app.buttons["Next"].tap()
    app.buttons["Next"].tap()
    let mode = app.switches["Make it a challenge"]
    XCTAssertEqual(mode.value as? String, "1")
    XCTAssertTrue(app.buttons["Persistent"].isSelected)
    app.buttons["Temporary"].tap()
    XCTAssertTrue(app.buttons["Temporary"].isSelected)
    XCTAssertEqual(mode.value as? String, "1")
    let formatHeading = app.staticTexts["Answer with"]
    XCTAssertTrue(formatHeading.exists)
    if !mode.isHittable { app.swipeUp() }
    mode.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    XCTAssertEqual(mode.value as? String, "0")
    XCTAssertTrue(app.buttons["Share"].isEnabled)
    XCTAssertTrue(formatHeading.waitForNonExistence(timeout: 5))
    capture("Create - temporary sight")
  }

  func testSubmittedTextResultUnlocksEntryAndOriginal() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    let person = ["username": "reviewer"]
    let image = try fixturePhoto()
    let post: [String: Any] = ["id": 92, "imageUrl": image, "isChallenge": true, "challengeType": "text", "user": person]
    let routes: [String: Any] = [
      "GET /api/feed/explore": ["posts": [post], "hasMore": false],
      "GET /api/posts/92": post,
      "GET /api/notifications/count": ["count": 0],
      "POST /api/challenges/92/submit": ["rank": 2, "points": 83, "similarityScore": 0.83],
      "GET /api/challenges/92/submissions": [
        "original": ["caption": "Sleepy eyes in the tree."],
        "submissions": [["id": 3, "rank": 1, "textGuess": "A sleepy tree.", "similarityScore": 0.91, "user": person]]
      ]
    ]
    app.launchEnvironment["EIDOLA_UI_RESPONSES"] = String(decoding: try JSONSerialization.data(withJSONObject: routes), as: UTF8.self)
    app.launchEnvironment["EIDOLA_REFERENCE_SCENE"] = "home"
    app.launch()
    let invitation = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Challenge ·")).firstMatch
    XCTAssertTrue(invitation.waitForExistence(timeout: 10))
    invitation.tap()
    app.buttons["Write your answer"].tap()
    XCTAssertFalse(app.staticTexts["Sleepy eyes in the tree."].exists)
    let field = app.descendants(matching: .any)["challenge.answer"].firstMatch
    field.tap()
    field.typeText("A face")
    let submit = app.buttons["Submit answer"]
    if !submit.isHittable { app.swipeUp() }
    submit.tap()
    XCTAssertTrue(app.staticTexts["Sleepy eyes in the tree."].waitForExistence(timeout: 10))
    capture("Challenge - scored result")
    let entries = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Other interpretations")).firstMatch
    if !entries.isHittable { app.swipeUp() }
    entries.tap()
    app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "A sleepy tree.")).firstMatch.tap()
    XCTAssertTrue(app.staticTexts["A sleepy tree."].waitForExistence(timeout: 5))
    capture("Challenge - full entry")
  }

  func testPhotoChainOpensVisitAndRetainsMembership() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    let photo = try fixturePhoto()
    let author = ["username": "northwindow"]
    let post: [String: Any] = ["id": 21, "type": "persistent", "imageUrl": photo, "title": "Tree on Broome Street", "user": author]
    let routes: [String: Any] = [
      "GET /api/feed/explore": ["posts": [post], "hasMore": false],
      "GET /api/posts/21": post, "GET /api/notifications/count": ["count": 0],
      "GET /api/chain/21": ["entries": [["id": 12, "position": 2, "photoUrl": photo, "caption": "Another pair of eyes.", "user": author]]],
      "GET /api/chain/21/can-join": ["canJoin": false, "reason": "already_joined"]
    ]
    app.launchEnvironment["EIDOLA_UI_RESPONSES"] = String(decoding: try JSONSerialization.data(withJSONObject: routes), as: UTF8.self)
    app.launchEnvironment["EIDOLA_REFERENCE_SCENE"] = "home"
    app.launch()
    let chain = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Photo chain")).firstMatch
    XCTAssertTrue(chain.waitForExistence(timeout: 10))
    chain.tap()
    let visit = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Visit #2")).firstMatch
    XCTAssertTrue(visit.waitForExistence(timeout: 10))
    capture("Chain - visits")
    visit.tap()
    XCTAssertTrue(app.staticTexts["Another pair of eyes."].waitForExistence(timeout: 5))
    capture("Chain - interpretation")
    app.navigationBars.buttons.element(boundBy: 0).tap()
    app.buttons["View photo chain"].tap()
    let membership = app.staticTexts["You have already joined this chain."]
    for _ in 0..<3 where !membership.isHittable { app.swipeUp() }
    XCTAssertTrue(membership.isHittable, app.debugDescription)
    XCTAssertFalse(app.alerts.firstMatch.exists)
    XCTAssertFalse(app.buttons["Join this chain"].exists)
    capture("Chain - joined")
  }

  func testProfilePrivateUploadAndModerationResolution() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    let routes: [String: Any] = [
      "GET /api/feed/explore": ["posts": [], "hasMore": false],
      "GET /api/notifications/count": ["count": 0],
      "GET /api/user/me": ["username": "reviewer", "postsCount": 0, "followersCount": 0, "followingCount": 0, "points": 7, "isAdmin": true],
      "GET /api/user/reviewer/posts": ["posts": [], "hasMore": false],
      "GET /api/upload/status": [["key": "private-photo", "status": "rejected", "createdAt": "2026-12-03T10:14:00Z"]],
      "GET /api/admin/stats": ["totalUsers": 8, "totalPosts": 6, "pendingReports": 1, "flaggedPosts": 0],
      "GET /api/admin/reports": ["reports": [["id": 7, "postId": 1, "reason": "spam", "status": "pending", "reporter": ["username": "reader"]]], "hasMore": false],
      "PATCH /api/admin/reports/7": ["success": true]
    ]
    app.launchEnvironment["EIDOLA_UI_RESPONSES"] = String(decoding: try JSONSerialization.data(withJSONObject: routes), as: UTF8.self)
    app.launchEnvironment["EIDOLA_REFERENCE_SCENE"] = "home"
    app.launch()
    app.buttons["Profile"].tap()
    let uploads = app.buttons["account.uploads"]
    XCTAssertTrue(uploads.waitForExistence(timeout: 10))
    capture("Profile - owner")
    uploads.tap()
    let rejected = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Upload rejected")).firstMatch
    XCTAssertTrue(rejected.waitForExistence(timeout: 8))
    rejected.tap()
    XCTAssertTrue(app.staticTexts["This upload did not pass content review. Only you can see this status."].exists)
    XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "discovery.photo.")).firstMatch.exists)
    capture("Uploads - rejected")
    app.navigationBars.buttons.element(boundBy: 0).tap()
    app.navigationBars.buttons.element(boundBy: 0).tap()
    app.buttons["Settings"].tap()
    app.buttons["Moderation"].tap()
    let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Spam")).firstMatch
    XCTAssertTrue(entry.waitForExistence(timeout: 8))
    entry.tap()
    capture("Moderation - report")
    app.buttons["Dismiss report"].tap()
    XCTAssertTrue(app.staticTexts["Report dismissed"].waitForExistence(timeout: 8))
  }

  func testZSignInAndLoadOwnProfile() throws {
    continueAfterFailure = false
    guard let password = ProcessInfo.processInfo.environment["EIDOLA_TEST_PASSWORD"],
      !password.isEmpty
    else {
      throw XCTSkip("E2E_TEST_PASSWORD is required for the production test account.")
    }
    let app = XCUIApplication()
    app.launch()
    let open = app.buttons["welcome.signIn"]
    XCTAssertTrue(open.waitForExistence(timeout: 30))
    open.tap()
    let identifier = app.textFields["clerk.auth.start.identifier"]
    XCTAssertTrue(identifier.waitForExistence(timeout: 30))
    identifier.tap()
    identifier.typeText("e2e-test@eidola.io")
    app.buttons["clerk.auth.start.continue"].tap()
    let field = app.secureTextFields["clerk.auth.signIn.password"].firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 30))
    // Pasting avoids including the credential in XCTest's typing activity log.
    UIPasteboard.general.string = password
    defer { UIPasteboard.general.items = [] }
    field.press(forDuration: 1)
    let paste = app.buttons["Paste"].firstMatch
    XCTAssertTrue(paste.waitForExistence(timeout: 8))
    paste.tap()
    let allowPaste = app.alerts.buttons["Allow Paste"]
    if allowPaste.waitForExistence(timeout: 2) { allowPaste.tap() }
    app.buttons["clerk.auth.signIn.continue"].tap()
    let profile = app.buttons["Profile"]
    XCTAssertTrue(profile.waitForExistence(timeout: 60))
    profile.tap()
    XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 30))
    app.terminate()
    app.launch()
    XCTAssertTrue(profile.waitForExistence(timeout: 30))
  }

  private func fixturePhoto() throws -> String {
    let url = try XCTUnwrap(Bundle(for: WelcomeTests.self).url(forResource: "tree", withExtension: "jpg"))
    let image = try XCTUnwrap(UIImage(contentsOfFile: url.path))
    let jpeg = try XCTUnwrap(image.jpegData(compressionQuality: 0.60))
    return "data:image/jpeg;base64," + jpeg.base64EncodedString()
  }

  private func selectLibraryPhoto(in app: XCUIApplication) {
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
  }

  private func capture(_ name: String) {
    let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    image.name = name
    image.lifetime = .keepAlways
    add(image)
  }
}
