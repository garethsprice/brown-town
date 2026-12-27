import XCTest

final class PlaybackUITests: XCTestCase {
    func testPlayAndStop() {
        let app = XCUIApplication()
        app.launchArguments = ["-RoomLight", "light"]
        app.launch()
        let button = app.buttons["playButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        XCTAssertEqual(button.label, "Play brown noise")
        attachScreenshot("Stopped")

        button.tap()
        expect(button, toRead: "Stop brown noise")
        attachScreenshot("Playing")
        // Faded words have to be hidden from VoiceOver too.
        XCTAssertTrue(app.staticTexts["phrase"].exists)
        XCTAssertFalse(app.staticTexts["hint"].exists)

        // Playback has to survive leaving the app.
        XCUIDevice.shared.press(.home)
        sleep(3)
        app.activate()
        expect(button, toRead: "Stop brown noise")

        button.tap()
        expect(button, toRead: "Play brown noise")
    }

    /// With no usable microphone it must fall back to steady noise, not stop.
    func testMatchTheRoomKeepsPlaying() {
        let app = XCUIApplication()
        app.launchArguments = ["-matchesRoom", "NO"] // Another test may have left it on.
        app.launch()
        let button = app.buttons["playButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        expect(button, toRead: "Stop brown noise")

        let toggle = app.switches["roomToggle"]
        flip(toggle)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        // The first time, the system asks for the microphone.
        for _ in 0 ..< 60 where !toggle.exists || toggle.value as? String != "1" {
            if allow.exists { allow.tap() }
            sleep(1)
        }
        expect(toggle, toBe: "1")
        sleep(5)
        attachScreenshot("Matching the room")
        expect(button, toRead: "Stop brown noise")

        sleep(12) // Long enough to be sure the screen has dimmed.
        wake(button)
        flip(toggle)
        expect(toggle, toBe: "0")
        button.tap()
        expect(button, toRead: "Play brown noise")
    }

    /// The real control loop with a made-up room. Also what the demo video records.
    func testDemoRoom() {
        let app = XCUIApplication()
        app.launchArguments = ["-DemoRoom", "YES", "-matchesRoom", "NO"]
        app.launch()
        let button = app.buttons["playButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        flip(app.switches["roomToggle"])
        button.tap()

        let status = app.staticTexts["roomStatus"]
        wait(for: status, toMatch: "SELF CONTAINS 'dB louder.'", in: app, seconds: 25)
        attachScreenshot("Room got louder")
        wait(for: status, toMatch: "SELF BEGINSWITH 'Listening'", in: app, seconds: 60)
        sleep(25) // The level is still easing down.
        // By now the screen has dimmed. The first tap only wakes it.
        attachScreenshot("Asleep")
        XCTAssertFalse(status.exists, "only the picture is left")
        wake(button)
        XCTAssertTrue(app.staticTexts["hint"].exists)
        XCTAssertTrue(status.exists)
        sleep(1)
        attachScreenshot("Woken")
        XCTAssertEqual(button.label, "Stop brown noise")
        button.tap()
        expect(button, toRead: "Play brown noise")
        sleep(2)
    }

    func testLooks() {
        for (room, tone) in [("light", "0.25"), ("light", "0"), ("light", "1"), ("dark", "0.25")] {
            let app = XCUIApplication()
            app.launchArguments = ["-RoomLight", room, "-tone", tone, "-matchesRoom", "NO"]
            app.launch()
            let button = app.buttons["playButton"]
            XCTAssertTrue(button.waitForExistence(timeout: 10))
            sleep(1)
            attachScreenshot("Look \(room) \(tone) stopped")
            button.tap()
            sleep(7)
            attachScreenshot("Look \(room) \(tone) playing")
            button.tap()
        }
        let app = XCUIApplication()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        sleep(1)
        attachScreenshot("Look large text")

        XCUIDevice.shared.orientation = .landscapeLeft
        app.launchArguments = ["-RoomLight", "light", "-tone", "0.25", "-matchesRoom", "NO"]
        app.launch()
        sleep(2)
        attachScreenshot("Look landscape")
        XCUIDevice.shared.orientation = .portrait
    }

    func testToneSlider() {
        let app = XCUIApplication()
        app.launchArguments = ["-RoomLight", "light"]
        app.launch()
        let slider = app.sliders["toneSlider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 10))
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        XCTAssertEqual(slider.value as? String, "100 percent bright")
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)).tap()
        XCTAssertEqual(slider.value as? String, "0 percent bright")
    }

    /// Touches the dimmed screen, which must do nothing but brighten it.
    private func wake(_ button: XCUIElement) {
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        sleep(1)
        XCTAssertEqual(button.label, "Stop brown noise")
    }

    /// The words go away when the screen dims, so touch the sky to get them back.
    private func wait(
        for status: XCUIElement, toMatch format: String, in app: XCUIApplication, seconds: TimeInterval
    ) {
        let predicate = NSPredicate(format: format)
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            // One look, since the words can go away between two.
            if let label = try? status.snapshot().label {
                if predicate.evaluate(with: label) { return }
            } else {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.1)).tap()
            }
            usleep(500_000)
        }
        XCTFail("Never matched \(format)")
    }

    /// Tapping the middle of a SwiftUI toggle hits its label, so aim for the switch.
    private func flip(_ toggle: XCUIElement) {
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    private func expect(_ toggle: XCUIElement, toBe value: String) {
        let match = expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: toggle)
        wait(for: [match], timeout: 10)
    }

    private func expect(_ button: XCUIElement, toRead label: String) {
        let match = expectation(for: NSPredicate(format: "label == %@", label), evaluatedWith: button)
        wait(for: [match], timeout: 10)
    }

    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
