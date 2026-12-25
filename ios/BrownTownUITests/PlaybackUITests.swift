import XCTest

final class PlaybackUITests: XCTestCase {
    func testPlayAndStop() {
        let app = XCUIApplication()
        app.launch()
        let button = app.buttons["playButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        XCTAssertEqual(button.label, "Play brown noise")
        attachScreenshot("Stopped")

        button.tap()
        expect(button, toRead: "Stop brown noise")
        attachScreenshot("Playing")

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
        for _ in 0 ..< 60 where toggle.value as? String != "1" {
            if allow.exists { allow.tap() }
            sleep(1)
        }
        expect(toggle, toBe: "1")
        sleep(5)
        attachScreenshot("Matching the room")
        expect(button, toRead: "Stop brown noise")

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
        let louder = expectation(for: NSPredicate(format: "label CONTAINS 'louder.'"), evaluatedWith: status)
        wait(for: [louder], timeout: 25)
        attachScreenshot("Room got louder")
        let settled = expectation(for: NSPredicate(format: "label BEGINSWITH 'Listening'"), evaluatedWith: status)
        wait(for: [settled], timeout: 60)
        sleep(25) // The level is still easing down.
        button.tap()
        expect(button, toRead: "Play brown noise")
        sleep(2)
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
