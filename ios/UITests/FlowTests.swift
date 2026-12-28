import XCTest

final class FlowTests: XCTestCase {
    /// The path every user takes: a link, the options, the download and the library.
    @MainActor
    func testDownloadFromLink() throws {
        let media = try XCTUnwrap(ProcessInfo.processInfo.environment["MEDIA_URL"])
        var link = URLComponents(string: "umtdownloader://download")!
        link.queryItems = [URLQueryItem(name: "url", value: media)]

        let app = XCUIApplication()
        app.launch()
        capture("1-downloads")
        app.open(try XCTUnwrap(link.url))
        let download = app.navigationBars.buttons["Download"]
        XCTAssertTrue(download.waitForExistence(timeout: 20))
        capture("2-options")
        download.tap()

        // iOS asks about notifications at the first download.
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 10) { allow.tap() }
        let isDone = app.staticTexts["Completed"].waitForExistence(timeout: 90)
        capture("3-completed")
        XCTAssertTrue(isDone)

        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.staticTexts["stream"].firstMatch.waitForExistence(timeout: 10))
        capture("4-library")
        app.tabBars.buttons["Settings"].tap()
        capture("5-settings")
    }

    @MainActor
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
