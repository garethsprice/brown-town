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
