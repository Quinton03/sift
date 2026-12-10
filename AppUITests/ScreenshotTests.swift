import XCTest

/// UI checks on the simulator with seeded mockup data (DEBUG launch arguments, App/LaunchArgs.swift).
/// testScreens saves one PNG per screen, orientation and appearance to $SIMULATOR_HOST_HOME/tq-shots/sift/,
/// named device-orientation-appearance-screen.png (iPhone: portrait only; iPad: portrait and landscape).
/// Pick screens with TEST_RUNNER_SIFT_SCREENS="summary,menu".
final class ScreenshotTests: XCTestCase {
    /// iPhone screens (the side-by-side check against design/mockup.html).
    static let screens: [(file: String, screen: String)] = [
        ("01-library", "library"), ("02-search", "search"), ("03-folder", "folder"),
        ("04-subfolder", "subfolder"), ("05-summary", "summary"), ("06-transcript", "transcript"),
        ("07-menu", "menu"), ("08-move", "move"), ("09-newfolder", "newfolder"),
        ("10-newsubfolder", "newsubfolder"), ("11-recorder", "recorder"), ("12-recorder-paused", "recorder-paused"),
        ("13-recorder-dest", "recorder-dest"), ("14-processing", "processing"), ("15-settings", "settings"),
        ("16-inbox", "inbox"), ("17-settings-chatgpt", "settings-chatgpt"),
    ]

    /// iPad screens. `screen` is the -uiScreen name ("library" = no screen arg). Extra steps run in `prepare`.
    static let padScreens: [(file: String, screen: String)] = [
        ("01-library", "library"), ("02-recording", "ops-recording"), ("03-transcript", "ops-transcript"),
        ("04-menu", "ops-menu"), ("05-foldermenu", "foldermenu"), ("06-move", "ops-move"),
        ("07-newfolder", "ops-newfolder"), ("08-settings", "ops-settings"), ("09-search", "search"),
        ("10-inbox", "inbox"), ("11-recorder", "recorder"), ("12-recorder-dest", "recorder-dest"),
        ("13-processing", "processing"), ("14-compact", "compact"), ("15-flip-to-compact", "flip-to-compact"),
        ("16-flip-to-split", "flip-to-split"),
    ]

    static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// "iphone16e", "ipadpro13", "ipadmini" (from the simulator name).
    static var deviceTag: String {
        let name = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? UIDevice.current.name
        let lower = name.lowercased()
        if lower.contains("mini") { return "ipadmini" }
        if lower.contains("ipad pro 13") || lower.contains("pro13") { return "ipadpro13" }
        if lower.contains("16e") { return "iphone16e" }
        return lower.filter { $0.isLetter || $0.isNumber }
    }

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch(_ screen: String?, appearance: String = "light", extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        var args = ["-uiSeed", "-uiAppearance", appearance]
        if let screen { args += ["-uiScreen", screen] }
        if screen == "settings-chatgpt" { args += ["-uiChatGPT", "sam@example.com"] }
        app.launchArguments = args + extra
        app.launch()
        return app
    }

    /// Landscape screenshots come back as portrait pixels plus an orientation flag; draw them upright.
    static func upright(_ shot: XCUIScreenshot) -> Data {
        let image = shot.image
        guard image.imageOrientation != .up else { return shot.pngRepresentation }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: image.size, format: format).pngData { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    func testScreens() throws {
        let env = ProcessInfo.processInfo.environment
        let only = env["SIFT_SCREENS"].flatMap { $0.isEmpty ? nil : Set($0.split(separator: ",").map(String.init)) }
        let home = env["SIMULATOR_HOST_HOME"] ?? NSTemporaryDirectory()
        let dir = URL(fileURLWithPath: home).appendingPathComponent("tq-shots/sift")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let pad = Self.isPad
        let list = pad ? Self.padScreens : Self.screens
        let orientations: [(String, UIDeviceOrientation)] = pad
            ? [("portrait", .portrait), ("landscape", .landscapeLeft)] : [("portrait", .portrait)]
        // Narrow a run with TEST_RUNNER_SIFT_ORIENTATIONS="landscape" / TEST_RUNNER_SIFT_APPEARANCES="dark".
        let orients = env["SIFT_ORIENTATIONS"].flatMap { $0.isEmpty ? nil : $0 }
        let looks = env["SIFT_APPEARANCES"].flatMap { $0.isEmpty ? nil : $0 }
        for (orientationName, orientation) in orientations where orients?.contains(orientationName) ?? true {
            XCUIDevice.shared.orientation = orientation
            for appearance in ["light", "dark"] where looks?.contains(appearance) ?? true {
                for item in list where only?.contains(item.screen) ?? true {
                    let app = pad ? launchPad(item.screen, appearance: appearance)
                                  : launch(item.screen, appearance: appearance)
                    // Let the seed, the overlays and their animations settle.
                    Thread.sleep(forTimeInterval: item.screen.contains("recorder") ? 2.5 : 1.5)
                    let name = "\(Self.deviceTag)-\(orientationName)-\(appearance)-\(item.file)"
                    let shot = XCUIScreen.main.screenshot()
                    try Self.upright(shot).write(to: dir.appendingPathComponent("\(name).png"))
                    let att = XCTAttachment(screenshot: shot)
                    att.name = name
                    att.lifetime = .keepAlways
                    add(att)
                    app.terminate()
                }
            }
        }
    }

    /// iPad screens with their extra steps.
    private func launchPad(_ screen: String, appearance: String) -> XCUIApplication {
        switch screen {
        case "library":
            return launch(nil, appearance: appearance)
        case "foldermenu":
            // Long press a folder row in the sidebar: the menu sits under the row.
            let app = launch("ops-recording", appearance: appearance)
            // A narrow window (portrait) shows the sidebar over the content after a tap on "Library".
            let row = app.staticTexts["New Generation Myanmar"].firstMatch
            if !row.waitForExistence(timeout: 3) || !row.isHittable {
                app.buttons["Library"].firstMatch.tap()
                Thread.sleep(forTimeInterval: 0.6)
            }
            if row.waitForExistence(timeout: 5) { row.press(forDuration: 0.8) }
            return app
        case "compact":
            return launch("ops-recording", appearance: appearance, extra: ["-uiForceCompact"])
        case "flip-to-compact":
            let app = launch("ops-recording", appearance: appearance, extra: ["-uiFlipSizeAt", "2"])
            Thread.sleep(forTimeInterval: 3)
            return app
        case "flip-to-split":
            let app = launch("ops-recording", appearance: appearance, extra: ["-uiForceCompact", "-uiFlipSizeAt", "2"])
            Thread.sleep(forTimeInterval: 3)
            return app
        default:
            return launch(screen, appearance: appearance)
        }
    }

    // MARK: - iPad layout

    /// A live resize across the size-class line keeps the folder and the recording (both ways).
    func testResizeKeepsPlace() throws {
        try XCTSkipUnless(Self.isPad, "iPad only")
        let toCompact = launch("ops-recording", extra: ["-uiFlipSizeAt", "5"])
        XCTAssertTrue(toCompact.staticTexts["Key points"].waitForExistence(timeout: 5))
        XCTAssertTrue(toCompact.staticTexts["Ops meetings"].exists)
        Thread.sleep(forTimeInterval: 5)
        // Compact: the recording page on top of the Lab / Ops meetings stack.
        XCTAssertTrue(toCompact.buttons["Back"].waitForExistence(timeout: 3))
        XCTAssertTrue(toCompact.staticTexts["Key points"].exists)
        toCompact.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(toCompact.staticTexts["Ops meetings"].waitForExistence(timeout: 3))
        toCompact.terminate()

        let toSplit = launch("ops-recording", extra: ["-uiForceCompact", "-uiFlipSizeAt", "5"])
        XCTAssertTrue(toSplit.buttons["Back"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 5)
        // Split: folder and recording side by side, no Back button (portrait keeps the sidebar closed).
        XCTAssertTrue(toSplit.staticTexts["Ops meetings"].waitForExistence(timeout: 3))
        XCTAssertTrue(toSplit.staticTexts["Key points"].exists)
        XCTAssertFalse(toSplit.buttons["Back"].exists)
    }

    /// Sidebar -> content -> detail; the record dock sits in the content column.
    func testSplitColumns() throws {
        try XCTSkipUnless(Self.isPad, "iPad only")
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch(nil)
        XCTAssertTrue(app.staticTexts["Library"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Record"].exists)
        let ngm = app.staticTexts.matching(NSPredicate(format: "label == %@", "New Generation Myanmar"))
        tapHittable(ngm)
        if !app.staticTexts["Board"].waitForExistence(timeout: 3) {
            print("tq1191: first sidebar tap had no effect, tapping again")
            tapHittable(ngm)
        }
        XCTAssertTrue(app.staticTexts["Board"].waitForExistence(timeout: 3))
        tapHittable(app.staticTexts.matching(NSPredicate(format: "label == %@", "Lab")))
        XCTAssertTrue(app.staticTexts["Ops meetings"].waitForExistence(timeout: 3))
        tapHittable(app.staticTexts.matching(NSPredicate(format: "label == %@", "Ops meetings")))
        XCTAssertTrue(app.staticTexts["Weekly ops sync"].waitForExistence(timeout: 3))
        tapHittable(app.staticTexts.matching(NSPredicate(format: "label == %@", "Weekly ops sync")))
        XCTAssertTrue(app.staticTexts["Key points"].waitForExistence(timeout: 3))
        // Library, folder and recording show at once.
        XCTAssertTrue(app.staticTexts["Library"].exists)
        XCTAssertTrue(app.buttons["Record"].exists)
    }

    // MARK: - Keyboard (iPhone and iPad)

    /// Cmd-F search, Shift-Cmd-N new folder, Cmd-N recorder; nothing while the recorder shows. Esc is not
    /// tested: XCUITest's Esc key never reached the app in the simulator (it did not close an open menu either).
    func testKeyboardShortcuts() {
        let app = launch("ops-recording", extra: ["-uiDemoRecorder"])
        XCTAssertTrue(app.staticTexts["Key points"].waitForExistence(timeout: 5))
        // The simulator drops the first hardware key after launch; Esc does nothing here.
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        app.typeKey("f", modifierFlags: .command)
        XCTAssertTrue(app.textFields["Search transcripts"].waitForExistence(timeout: 3))
        app.typeKey("n", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.textFields["Name"].waitForExistence(timeout: 3))
        // Close the sheet with its scrim (top of the window).
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(waitGone(app.textFields["Name"], 3))
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 3))
        app.typeKey("n", modifierFlags: [.command, .shift])
        app.typeKey("f", modifierFlags: .command)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(app.textFields["Name"].exists)
        XCTAssertTrue(app.buttons["Stop"].exists)
    }

    /// A recording that disappears while open: the iPad detail column clears, the iPhone page pops. No crash.
    func testDeletedWhileOpen() {
        let app = launch("ops-recording")
        XCTAssertTrue(app.staticTexts["Key points"].waitForExistence(timeout: 5))
        app.buttons["More"].firstMatch.tap()
        app.buttons["Delete"].firstMatch.tap()
        let confirm = app.buttons["Delete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        XCTAssertTrue(waitGone(app.staticTexts["Key points"], 4))
        XCTAssertTrue(app.staticTexts["Ops meetings"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// A narrow iPad window (portrait) hides the sidebar: open it with the "Library" button. Other layouts
    /// already show the Library.
    private func showLibrary(_ app: XCUIApplication) {
        guard Self.isPad else { return }
        let recent = app.staticTexts["Recent"]
        if recent.waitForExistence(timeout: 3) && recent.isHittable { return }
        let button = app.buttons["Library"].firstMatch
        if button.waitForExistence(timeout: 3) { button.tap() }
        _ = recent.waitForExistence(timeout: 3)
    }

    /// Taps the first on-screen match (a closing sidebar can still hold an off-screen copy).
    private func tapHittable(_ query: XCUIElementQuery, timeout: TimeInterval = 3) {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let hit = query.allElementsBoundByIndex.first(where: { $0.exists && $0.isHittable }) {
                hit.tap()
                return
            }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline
        XCTFail("Nothing on screen to tap")
    }

    private func waitGone(_ element: XCUIElement, _ timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !element.exists { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return !element.exists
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
        showLibrary(app)
        XCTAssertTrue(app.staticTexts["Library"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Recent"].exists)
        tapHittable(app.staticTexts.matching(NSPredicate(format: "label == %@", "Lab")))
        XCTAssertTrue(app.staticTexts["Ops meetings"].waitForExistence(timeout: 3))
        tapHittable(app.staticTexts.matching(NSPredicate(format: "label == %@", "Ops meetings")))
        XCTAssertTrue(app.staticTexts["Weekly ops sync"].waitForExistence(timeout: 3))
        tapHittable(app.staticTexts.matching(NSPredicate(format: "label == %@", "Weekly ops sync")))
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
        Thread.sleep(forTimeInterval: 0.5)
        showLibrary(app)
        XCTAssertTrue(app.staticTexts["Grants"].waitForExistence(timeout: 3))
    }
}
