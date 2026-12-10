import XCTest

/// UI checks on the simulator with seeded mockup data (DEBUG launch arguments, App/LaunchArgs.swift).
/// testScreens saves one PNG per screen and appearance to $SIMULATOR_HOST_HOME/tq-shots/sift/ for the
/// side-by-side check against design/mockup.html. Pick screens with TEST_RUNNER_SIFT_SCREENS="summary,menu".
final class ScreenshotTests: XCTestCase {
    static let screens: [(file: String, screen: String)] = [
        ("01-library", "library"), ("02-search", "search"), ("03-folder", "folder"),
        ("04-subfolder", "subfolder"), ("05-summary", "summary"), ("06-transcript", "transcript"),
        ("07-menu", "menu"), ("08-move", "move"), ("09-newfolder", "newfolder"),
        ("10-newsubfolder", "newsubfolder"), ("11-recorder", "recorder"), ("12-recorder-paused", "recorder-paused"),
        ("13-recorder-dest", "recorder-dest"), ("14-processing", "processing"), ("15-settings", "settings"),
        ("16-inbox", "inbox"), ("17-settings-chatgpt", "settings-chatgpt"),
    ]

    override func setUp() {
        continueAfterFailure = true
    }

    private func launch(_ screen: String?, appearance: String = "light") -> XCUIApplication {
        let app = XCUIApplication()
        var args = ["-uiSeed", "-uiAppearance", appearance]
        if let screen { args += ["-uiScreen", screen] }
        if screen == "settings-chatgpt" { args += ["-uiChatGPT", "sam@example.com"] }
        app.launchArguments = args
        app.launch()
        return app
    }

    func testScreens() throws {
        let env = ProcessInfo.processInfo.environment
        let only = env["SIFT_SCREENS"].flatMap { $0.isEmpty ? nil : Set($0.split(separator: ",").map(String.init)) }
        let home = env["SIMULATOR_HOST_HOME"] ?? NSTemporaryDirectory()
        let dir = URL(fileURLWithPath: home).appendingPathComponent("tq-shots/sift")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for appearance in ["light", "dark"] {
            for item in Self.screens where only?.contains(item.screen) ?? true {
                let app = launch(item.screen, appearance: appearance)
                // Let the seed, the overlays and their animations settle.
                Thread.sleep(forTimeInterval: item.screen.hasPrefix("recorder") ? 2.5 : 1.5)
                let shot = XCUIScreen.main.screenshot()
                try shot.pngRepresentation.write(to: dir.appendingPathComponent("\(item.file)-\(appearance).png"))
                let att = XCTAttachment(screenshot: shot)
                att.name = "\(item.file)-\(appearance)"
                att.lifetime = .keepAlways
                add(att)
                app.terminate()
            }
        }
    }

    /// Sign in with ChatGPT, redirect path only (no OpenAI): the loopback listener on 127.0.0.1, the system
    /// browser sheet, the callback, and the 302 to com.quinton.sift://auth-done that closes the sheet.
    func testAuthLoopback() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiSeed", "-uiAuthLoopback", "-uiScreen", "settings"]
        app.launch()
        let button = app.buttons["Continue with ChatGPT"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        // iOS asks once: "Sift" wants to use "127.0.0.1" to sign in.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if springboard.buttons["Continue"].exists { springboard.buttons["Continue"].tap(); break }
            if app.buttons["Continue"].exists { app.buttons["Continue"].tap(); break }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertTrue(app.staticTexts["Loopback OK"].waitForExistence(timeout: 20))
    }

    /// Settings with a signed-in ChatGPT account: email, Manage usage, Sign out, the account's models.
    func testSettingsSignedIn() {
        let app = launch("settings-chatgpt")
        XCTAssertTrue(app.staticTexts["sam@example.com"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Sign out"].exists)
        XCTAssertTrue(app.buttons["Manage usage"].exists)
        // Model rows are buttons, so the name is the button label.
        XCTAssertTrue(app.buttons["GPT-6.1 Terra"].exists || app.staticTexts["GPT-6.1 Terra"].exists)
        XCTAssertFalse(app.buttons["Continue with ChatGPT"].exists)
    }

    /// Library -> folder -> subfolder -> recording -> Transcript tab.
    func testNavigation() {
        let app = launch(nil)
        XCTAssertTrue(app.staticTexts["Library"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Recent"].exists)
        app.staticTexts["Lab"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Ops meetings"].waitForExistence(timeout: 3))
        app.staticTexts["Ops meetings"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Weekly ops sync"].waitForExistence(timeout: 3))
        app.staticTexts["Weekly ops sync"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Key points"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Action items"].exists)
        app.descendants(matching: .any)["Transcript"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["0:12"].waitForExistence(timeout: 3))
    }

    /// Search finds a recording by a word that is only in its transcript or summary.
    func testSearch() {
        let app = launch("search")
        let field = app.textFields["Search transcripts"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("ops")
        XCTAssertTrue(app.staticTexts["Weekly ops sync"].waitForExistence(timeout: 3))
        field.typeText("zzqx")
        XCTAssertTrue(app.staticTexts["Nothing found."].waitForExistence(timeout: 3))
    }

    /// A new top-level folder shows up in the tree.
    func testNewFolder() {
        let app = launch("newfolder")
        let name = app.textFields["Name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Grants")
        app.buttons["Create"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Grants"].waitForExistence(timeout: 3))
    }
}
