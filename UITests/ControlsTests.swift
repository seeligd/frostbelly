import XCTest

final class ControlsTests: XCTestCase {
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }

    func testFirstRaceShowsTutorialThenTouchControlsWork() {
        let app = XCUIApplication(); app.launchArguments = ["-seenTutorial", "NO"]; app.launch()
        XCTAssertTrue(app.buttons["race"].waitForExistence(timeout: 20)); shot("title")
        XCTAssertEqual(app.buttons["race"].frame.midX, app.windows.firstMatch.frame.midX, accuracy: 1); app.buttons["Capybara"].tap(); app.buttons["race"].tap()
        XCTAssertTrue(app.buttons["letsgo"].waitForExistence(timeout: 5)); shot("tutorial")
        app.buttons["letsgo"].tap()
        let time = app.staticTexts["time"]; XCTAssertTrue(time.waitForExistence(timeout: 5))
        sleep(5); XCTAssertNotEqual(time.label, "0:00.00"); shot("racing")
        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.6))
        left.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.6)), withVelocity: .fast, thenHoldForDuration: 0.6); shot("steered")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.45)).press(forDuration: 0.7); shot("jumped")
        let mid = CGVector(dx: 0.7, dy: 0.6)
        app.coordinate(withNormalizedOffset: mid).press(forDuration: 0.01, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.25)), withVelocity: .fast, thenHoldForDuration: 0); shot("flicked")
        let map = app.descendants(matching: .any)["map"].firstMatch; XCTAssertTrue(map.exists)
        XCTAssertGreaterThan(Int((map.value as? String ?? "").prefix { $0.isNumber }) ?? 0, 0, "the map should show progress")
        let screen = app.windows.firstMatch.frame, pause = app.buttons["pause"].frame, paddle = app.buttons["Paddle"].frame
        XCTAssertEqual(map.frame.maxX, paddle.maxX, accuracy: 1); XCTAssertEqual(map.frame.minY, pause.minY, accuracy: 1)
        XCTAssertEqual(pause.minX, 22, accuracy: 1); XCTAssertEqual(pause.minY, 22, accuracy: 1); XCTAssertEqual(screen.maxY - paddle.maxY, 22, accuracy: 1)
        app.buttons["pause"].tap(); XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 3)); shot("paused")
        app.buttons["howto"].tap(); XCTAssertTrue(app.buttons["letsgo"].waitForExistence(timeout: 3)); app.buttons["letsgo"].tap()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 3))
    }

    /// Whichever way up the phone is, the right side lines up and stays clear of the camera.
    func testMarginsBothWaysUp() {
        let app = XCUIApplication(); app.launchArguments = ["--demo", "-course", "lantern-lakes"]
        XCUIDevice.shared.orientation = .landscapeLeft; app.launch()
        let map = app.descendants(matching: .any)["map"].firstMatch, paddle = app.buttons["Paddle"]; XCTAssertTrue(map.waitForExistence(timeout: 20))
        var gaps: [CGFloat] = []
        for (name, way) in [("left", UIDeviceOrientation.landscapeLeft), ("right", .landscapeRight)] {
            XCUIDevice.shared.orientation = way; sleep(4); shot("margins-\(name)")
            XCTAssertEqual(map.frame.maxX, paddle.frame.maxX, accuracy: 1)
            gaps.append(app.windows.firstMatch.frame.maxX - map.frame.maxX)
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertEqual(gaps[0], 22, accuracy: 1)
        if UIDevice.current.userInterfaceIdiom == .phone { XCTAssertGreaterThan(gaps[1], 50) } else { XCTAssertEqual(gaps[1], 22, accuracy: 1) }
    }

    func testDraggingTheTitleLooksAround() {
        let app = XCUIApplication(); app.launchArguments = ["-seenTutorial", "YES", "-hasLookedAround", "NO", "-course", "lantern-lakes"]; app.launch()
        XCTAssertTrue(app.staticTexts["lookhint"].waitForExistence(timeout: 20)); shot("look-before")
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
        at(0.7, 0.2).press(forDuration: 0.05, thenDragTo: at(0.75, 0.9), withVelocity: .slow, thenHoldForDuration: 0.1); shot("look-above")
        XCTAssertFalse(app.staticTexts["lookhint"].exists)
        at(0.9, 0.5).press(forDuration: 0.05, thenDragTo: at(0.45, 0.5), withVelocity: .slow, thenHoldForDuration: 0.1); shot("look-round")
        app.windows.firstMatch.pinch(withScale: 0.4, velocity: -1); shot("look-far")
        app.buttons["race"].tap(); XCTAssertTrue(app.staticTexts["time"].waitForExistence(timeout: 5)); sleep(20); shot("map")
    }

    func testTutorialCanBeReopenedFromTheTitle() {
        let app = XCUIApplication(); app.launchArguments = ["-seenTutorial", "YES", "-character", "2"]; app.launch()
        XCTAssertTrue(app.buttons["howto"].waitForExistence(timeout: 20)); shot("walrus"); app.buttons["howto"].tap()
        XCTAssertTrue(app.buttons["letsgo"].waitForExistence(timeout: 5)); shot("help"); app.buttons["letsgo"].tap()
        XCTAssertTrue(app.buttons["race"].waitForExistence(timeout: 5))
    }

    /// Keyboard controls are only listed when there is a keyboard, and choices stick.
    func testSettings() {
        for keyboard in [false, true] {
            let app = XCUIApplication(); app.launchArguments = ["-seenTutorial", "YES", keyboard ? "--keyboard" : "--no-keyboard"]; app.launch()
            XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20)); app.buttons["Settings"].tap()
            let done = app.buttons["done"]; XCTAssertTrue(done.waitForExistence(timeout: 5)); sleep(1); shot("settings-\(keyboard ? "keyboard" : "touch")")
            XCTAssertEqual(app.staticTexts["Change view"].exists, keyboard); XCTAssertTrue(app.windows.firstMatch.frame.contains(done.frame)); XCTAssertTrue(done.isHittable)
            app.buttons["Tilt"].tap(); XCTAssertTrue(app.buttons["Tilt"].isSelected); shot("settings-tilt-\(keyboard)")
            app.buttons["Touch"].tap(); XCTAssertTrue(app.buttons["Touch"].isSelected)
            done.tap(); XCTAssertTrue(app.buttons["race"].waitForExistence(timeout: 5))
        }
    }

    /// The button steps through all three views and comes back to the first.
    func testCameraButtonChangesTheView() {
        let app = XCUIApplication(); app.launchArguments = ["--demo", "-course", "lantern-lakes"]; XCUIDevice.shared.orientation = .landscapeLeft; app.launch()
        let view = app.buttons["view"], pause = app.buttons["pause"]; XCTAssertTrue(view.waitForExistence(timeout: 20)); sleep(7)
        XCTAssertEqual(view.frame.midX, pause.frame.midX, accuracy: 1); XCTAssertGreaterThan(view.frame.minY, pause.frame.maxY)
        let first = view.value as? String; var seen: [String] = []
        for i in 0..<3 { seen.append(view.value as? String ?? ""); sleep(2); shot("view-\(i)-\(seen[i])"); view.tap() }
        XCTAssertEqual(Set(seen), ["Behind", "High and far", "First person"]); XCTAssertEqual(view.value as? String, first)
    }

    /// Messages replace each other quickly here, short then long, which once squeezed the long one into an ellipsis.
    func testMessagesAreNeverCutOff() {
        let app = XCUIApplication(); app.launchArguments = ["--demo", "--messages", "-course", "aurora-plunge"]; app.launch()
        XCTAssertTrue(app.staticTexts["time"].waitForExistence(timeout: 20)); sleep(4)
        let window = app.windows.firstMatch.frame, message = app.staticTexts["message"].firstMatch
        for i in 0..<16 {
            shot("message-\(i)")
            if message.exists { XCTAssertTrue(window.contains(message.frame), message.label); XCTAssertLessThan(message.frame.midY, window.height * 0.2, message.label) }
        }
    }

    func testARaceEndsWithResults() {
        let app = XCUIApplication(); app.launchArguments = ["--demo", "-course", "powder-meadow", "-character", "1",
            "-best.powder-meadow.v2", "40", "-runs.powder-meadow.v2", "(\"40 0\", \"41.5 2\", \"43.25 1\", \"44 0\", \"45 2\", \"46 0\")"]; XCUIDevice.shared.orientation = .landscapeLeft; app.launch()
        XCTAssertTrue(app.staticTexts["result"].waitForExistence(timeout: 120)); sleep(1); shot("result")
        XCTAssertEqual(app.buttons["again"].frame.midX, app.windows.firstMatch.frame.midX, accuracy: 1)
        XCTAssertTrue(app.staticTexts["gap"].label.hasSuffix("s behind your best"), app.staticTexts["gap"].label)
        XCTAssertTrue(app.staticTexts["0:40.00"].exists); XCTAssertTrue(app.staticTexts["+1.50"].exists)
        XCTAssertTrue(app.staticTexts["7"].exists, "a run outside the top five still shows its rank")
    }

    func testChoosingACourseLoadsIt() {
        let app = XCUIApplication(); app.launchArguments = ["-seenTutorial", "YES"]; XCUIDevice.shared.orientation = .landscapeLeft; app.launch()        // `-course` would override the choice
        XCTAssertTrue(app.buttons["course"].waitForExistence(timeout: 20)); let before = app.buttons["course"].label; app.buttons["course"].tap()
        let names = ["Powder Meadow (Easy)", "Silver River (Easy)", "First Light (Medium)", "Lantern Lakes (Medium)", "The Long Way Down (Medium)", "Mirage Canyon (Medium)", "Blue Ice Canyon (Hard)", "Split Peak (Hard)", "Lost City (Hard)", "Neon Bowl (Hard)", "Aurora Plunge (Expert)", "Razorback Ridge (Expert)"]
        XCTAssertTrue(app.buttons[names[0]].waitForExistence(timeout: 5)); shot("menu")
        let screen = app.windows.firstMatch.frame, height = app.buttons[names[0]].frame.height
        for n in names {
            let b = app.buttons[n]; XCTAssertTrue(b.isHittable, n); XCTAssertTrue(screen.contains(b.frame), "\(n) is off the screen")
            XCTAssertEqual(b.frame.height, height, accuracy: 1, "\(n) wraps")
        }
        let pick = before.contains("Powder Meadow") ? "Silver River" : "Powder Meadow"
        app.buttons["\(pick) (Easy)"].tap()
        XCTAssertTrue(app.buttons["course"].waitForExistence(timeout: 10))
        let chosen = expectation(for: NSPredicate(format: "label CONTAINS %@", pick), evaluatedWith: app.buttons["course"]); wait(for: [chosen], timeout: 15)
        XCTAssertTrue(app.buttons["race"].waitForExistence(timeout: 10))
    }
}
