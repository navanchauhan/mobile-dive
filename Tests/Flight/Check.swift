import XCTest

@MainActor final class UI: XCTestCase {
    private var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }

    func testTaskMemory() {
        let app = open("--test-paired", "--test-signed-in", "--test-preview", "ready", "--test-resume")
        button(app, "flight.memory").tap()
        let objective = app.textFields["task.original"]
        XCTAssertTrue(objective.waitForExistence(timeout: 6))
        objective.tap()
        objective.typeText("Blue marker")
        button(app, "task.save").tap()
        XCTAssertTrue(app.navigationBars["Task saved"].waitForExistence(timeout: 8))
        app.terminate()
        app.launch()
        button(app, "flight.memory").tap()
        XCTAssertTrue(objective.waitForExistence(timeout: 6))
        XCTAssertEqual(objective.value as? String, "Blue marker")
        XCTAssertFalse(app.buttons["task.resume"].isEnabled)
        let step = app.textFields["task.next"]
        step.tap()
        step.typeText("Inspect only")
        button(app, "task.resume").tap()
        visible(app, "Switch directly to the app you want to continue in.")
        XCTAssertFalse(app.staticTexts["Say what you need when the Home Screen appears."].exists)
        button(app, "flight.stop").tap()
        button(app, "flight.memory").tap()
        let clear = app.buttons["task.clear"]
        XCTAssertTrue(objective.waitForExistence(timeout: 8))
        for _ in 0..<3 where !clear.isHittable { app.swipeUp() }
        button(app, "task.clear").tap()
        let confirm = app.buttons.matching(NSPredicate(format: "identifier == 'task.confirmClear' OR label == 'Clear memory'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 6))
        confirm.tap()
        button(app, "flight.memory").tap()
        XCTAssertTrue(objective.waitForExistence(timeout: 6))
        XCTAssertNotEqual(objective.value as? String, "Blue marker")
        app.terminate()
        let live = open("--test-paired", "--test-signed-in", "--test-preview", "listening")
        button(live, "flight.pause").tap()
        button(live, "flight.memory")
    }
    /// Exercise actual app text and hit targets on each form factor. The
    /// simulator build also checks the registered PostScript font names.
    func testReadingLayout() throws {
        let app = open("--test-paired", "--test-signed-in", "--test-preview", "ready")
        defer { app.terminate() }
        let start = button(app, "flight.start")
        // Subtracting fractional AX screen coordinates can yield 43.999999999999986.
        let minimumHitSize: CGFloat = 44 - 0.001
        for id in ["flight.start", "flight.settings", "flight.memory", "flight.help"] {
            let target = button(app, id)
            XCTAssertGreaterThanOrEqual(target.frame.height, minimumHitSize, id)
            XCTAssertGreaterThanOrEqual(target.frame.width, minimumHitSize, id)
            XCTAssertTrue(app.frame.contains(target.frame), id)
            XCTAssertFalse(target.label.isEmpty)
        }
        XCTAssertFalse(app.buttons["Follow me on X"].exists)
        XCTAssertFalse(app.buttons["Buy me a coffee"].exists)
        XCTAssertTrue(start.isEnabled)
        capture(app, "reading")
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .contrast])
        let original = app.staticTexts["Ready when you are"].firstMatch.frame.height
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        visible(app, "Ready when you are")
        XCTAssertGreaterThan(app.staticTexts["Ready when you are"].firstMatch.frame.height, original)
        capture(app, "large-text")
        let largeStart = app.buttons["flight.start"].firstMatch
        XCTAssertTrue(largeStart.isHittable && largeStart.isEnabled)
        XCTAssertTrue(app.frame.contains(largeStart.frame))
        XCTAssertGreaterThanOrEqual(largeStart.frame.height, minimumHitSize)
        capture(app, "large-controls")
        largeStart.tap()
        visible(app, "Share your screen")
        let cancel = app.buttons["flight.stop"].firstMatch
        XCTAssertTrue(cancel.isHittable)
        cancel.tap()
        button(app, "flight.memory").tap()
        XCTAssertTrue(app.textFields["task.next"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Close"].firstMatch.isHittable)
        XCTAssertTrue(app.buttons["task.save"].firstMatch.isHittable)
        capture(app, "large-memory")
    }
    func testNightContrast() throws {
        let app = open("--test-paired", "--test-signed-in", "--test-preview", "ready",
                       "-flight.edition", "Night")
        defer { app.terminate() }
        button(app, "flight.start")
        capture(app, "night-contrast")
        try app.performAccessibilityAudit(for: [.contrast, .textClipped, .sufficientElementDescription])
    }

    func testLiveEvaluation() {
        let app = open("--test-paired", "--test-signed-in", "--test-preview", "ready")
        defer { app.terminate() }
        button(app, "flight.settings").tap()
        revealSettingsRow(app, "flight.eval")
        button(app, "flight.eval").tap()
        let toggle = app.switches["eval.enable"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout:6))
        XCTAssertFalse(app.buttons["eval.live"].exists)
        toggle.tap()
        func begin() {
            button(app,"eval.live").tap()
            button(app,"Record board").tap()
            visible(app,"Recording board")
        }
        begin()
        button(app,"live.discard").tap()
        XCTAssertFalse(app.buttons["eval.review"].exists)
        begin()
        button(app,"live.cell.11").tap()
        button(app,"live.follow").tap()
        button(app,"live.down").tap()
        XCTAssertEqual(app.staticTexts["live.position"].firstMatch.label,"Marker B2 · Target D3")
        capture(app,"live-board")
        button(app,"live.save").tap()
        button(app,"eval.review").tap()
        visible(app,"Board replay")
        XCTAssertFalse(app.buttons["eval.upload"].firstMatch.isEnabled)
        for n in 2...4 {
            button(app,"live.next").tap()
            XCTAssertTrue(app.staticTexts["live.frame"].firstMatch.label.hasPrefix("Frame \(n) of 4"))
        }
        XCTAssertTrue(app.staticTexts["live.outcome"].firstMatch.label.contains("move down"))
        button(app,"live.previous").tap()
        XCTAssertTrue(app.staticTexts["live.outcome"].firstMatch.label.contains("move right"))
        capture(app,"live-replay")
        if let url = Bundle(for:UI.self).url(forResource:"Recipient",withExtension:"txt") {
            guard let lines = try? String(contentsOf:url,encoding:.utf8).components(separatedBy:"\n"),
                  lines.count == 2 else { return XCTFail("Missing test recipient") }
            button(app,"eval.export").tap()
            let code = app.textFields["export.code"].firstMatch
            XCTAssertTrue(code.waitForExistence(timeout:6))
            XCTAssertFalse(app.buttons["export.save"].exists)
            code.tap()
            code.typeText(lines[0]+"\n")
            let fingerprint = app.staticTexts["export.fingerprint"].firstMatch
            XCTAssertTrue(fingerprint.waitForExistence(timeout:8))
            XCTAssertEqual(fingerprint.label,lines[1])
            XCTAssertFalse(app.buttons["export.save"].exists)
            button(app,"export.confirm").tap()
            XCTAssertTrue(app.staticTexts["export.digest"].firstMatch.waitForExistence(timeout:6))
            button(app,"export.save").tap()
            visible(app,"Encrypted copy saved.")
            XCTAssertFalse(app.buttons["export.save"].exists)
            capture(app,"encrypted-copy")
            button(app,"export.back").tap()
        }
        button(app,"eval.back").tap()
        button(app,"eval.delete").tap()
        button(app,"Delete").tap()
        XCTAssertTrue(app.buttons["eval.review"].firstMatch.waitForNonExistence(timeout:4))
        begin()
        button(app,"eval.done").tap()
        button(app,"flight.eval").tap()
        XCTAssertTrue(toggle.waitForExistence(timeout:6))
        XCTAssertFalse(app.buttons["live.save"].exists || app.buttons["eval.live"].exists)
    }

    func testSyntheticEvaluation() {
        let app = open("--test-paired", "--test-signed-in", "--test-preview", "ready")
        defer { app.terminate() }
        button(app, "flight.settings").tap()
        revealSettingsRow(app, "flight.eval")
        button(app, "flight.eval").tap()
        let toggle = app.switches["eval.enable"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["eval.start"].exists)
        toggle.tap()
        func start() {
            button(app, "eval.start").tap()
            button(app, "Start recording").tap()
        }
        start()
        button(app, "eval.stop").tap()
        XCTAssertFalse(app.buttons["eval.review"].exists)
        start()
        button(app, "eval.finish").tap()
        button(app, "eval.review").tap()
        visible(app, "Grid replay")
        XCTAssertFalse(app.buttons["eval.upload"].firstMatch.isEnabled)
        capture(app, "eval-review")
        button(app, "eval.back").tap()
        button(app, "eval.delete").tap()
        button(app, "Delete").tap()
        XCTAssertTrue(app.buttons["eval.review"].firstMatch.waitForNonExistence(timeout: 4))
        button(app, "eval.done").tap()
        button(app, "flight.eval").tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["eval.start"].exists)
    }

    func testSkydiveRecordingConsent() {
        let app = open("--test-paired", "--test-signed-in", "--test-preview", "ready")
        defer { app.terminate() }
        XCTAssertFalse(app.staticTexts["flight.recording.armed"].exists)
        button(app, "flight.settings").tap()
        revealSettingsRow(app, "flight.eval")
        button(app, "flight.eval").tap()
        let toggle = app.switches["eval.enable"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 6))
        toggle.tap()
        button(app, "eval.skydive.arm").tap()
        button(app, "Cancel").tap()
        XCTAssertFalse(app.staticTexts["eval.skydive.armed"].exists)
        button(app, "eval.skydive.arm").tap()
        button(app, "Arm recording").tap()
        XCTAssertTrue(app.staticTexts["eval.skydive.armed"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(app.switches["eval.skydive.audio"].firstMatch.exists)
        button(app, "eval.done").tap()
        button(app, "flight.done").tap()
        XCTAssertTrue(app.staticTexts["flight.recording.armed"].firstMatch.waitForExistence(timeout: 6))
        button(app, "flight.recording.disarm").tap()
        XCTAssertTrue(app.staticTexts["flight.recording.armed"].firstMatch.waitForNonExistence(timeout: 4))
    }

    /// Only for FLIGHT_AUDIENCE=DIVE_PUBLIC. Recording and export stay, the receiver goes.
    func testPublicBuildHasNoReceiver() throws {
        let app = open("--test-paired", "--test-signed-in", "--test-preview", "ready")
        defer { app.terminate() }
        button(app, "flight.settings").tap()
        revealSettingsRow(app, "flight.eval")
        button(app, "flight.eval").tap()
        let toggle = app.switches["eval.enable"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 6))
        toggle.tap()
        XCTAssertTrue(button(app, "eval.skydive.arm").exists)
        if app.secureTextFields["eval.token"].exists { throw XCTSkip("Internal build") }
        button(app, "eval.start").tap()
        button(app, "Start recording").tap()
        button(app, "eval.finish").tap()
        button(app, "eval.review").tap()
        XCTAssertTrue(button(app, "eval.export").exists)
        XCTAssertFalse(app.buttons["eval.upload"].exists)
        XCTAssertFalse(app.secureTextFields["eval.token"].exists)
    }

    func testActionSpeed() {
        let app = open("--test-paired", "--test-signed-in", "--test-preview", "ready")
        defer { XCUIDevice.shared.orientation = .portrait; app.terminate() }
        func option(_ name: String) -> XCUIElement {
            let id = "speed." + name
            revealSettingsRow(app, id)
            let choice = button(app, id)
            XCTAssertGreaterThanOrEqual(choice.frame.height, 43.99)
            XCTAssertTrue(app.frame.contains(choice.frame))
            return choice
        }
        button(app, "flight.settings").tap()
        XCTAssertTrue(option("Balanced").isSelected)
        for name in ["Deliberate", "Fast"] {
            let choice = option(name)
            choice.tap()
            XCTAssertTrue(choice.isSelected)
        }
        app.terminate()
        app.launch()
        button(app, "flight.settings").tap()
        XCTAssertTrue(option("Fast").isSelected)
        option("Balanced").tap()
        let sizes: [(UIDeviceOrientation, String)] = device == "iPad"
            ? [(.portrait, "portrait"), (.landscapeLeft, "left"), (.landscapeRight, "right")]
            : [(.portrait, "portrait")]
        for (orientation, name) in sizes {
            XCUIDevice.shared.orientation = orientation
            for theme in ["Paper", "Night"] {
                revealSettingsRow(app, "appearance." + theme)
                button(app, "appearance." + theme).tap()
                XCTAssertTrue(option("Balanced").isSelected)
                XCTAssertTrue(app.buttons["speed.Fast"].isHittable)
                XCTAssertTrue(app.buttons["speed.Deliberate"].isHittable)
                let label = "speed-" + theme.lowercased() + "-" + name
                if orientation == .portrait { capture(app, label) }
                else {
                    XCTAssertGreaterThan(app.frame.width, app.frame.height)
                    captureRotatedScreen(label)
                }
            }
        }
        revealSettingsRow(app, "appearance.System")
        button(app, "appearance.System").tap()
    }

    func testEditionSelection() {
        let app = open("--test-paired", "--test-signed-in", "--test-preview", "ready")
        defer { app.terminate() }
        button(app, "flight.settings").tap()
        for name in ["Night", "Paper", "System"] {
            let choice = button(app, "appearance." + name)
            choice.tap()
            XCTAssertTrue(choice.isSelected, name)
            capture(app, "edition-" + name.lowercased())
        }
        button(app, "flight.done").tap()
        button(app, "flight.start")
    }

    func testIPadFullScreen() throws {
        try XCTSkipUnless(device == "iPad")
        let app = open()
        defer { XCUIDevice.shared.orientation = .portrait; app.terminate() }
        for (orientation, name) in [(UIDeviceOrientation.portrait, "portrait"),
                                    (.landscapeLeft, "landscape-left"), (.landscapeRight, "landscape-right")] {
            XCUIDevice.shared.orientation = orientation
            let landscape = orientation != .portrait
            let rotated = NSPredicate { _, _ in
                (app.frame.width > app.frame.height) == landscape
            }
            expectation(for: rotated, evaluatedWith: app)
            waitForExpectations(timeout: 6)
            visible(app, "Your iPad, by voice")
            let pair = button(app, "flight.pair")
            XCTAssertEqual(pair.label, "Pair this iPad")
            XCTAssertTrue(app.frame.contains(pair.frame))
            XCTAssertTrue(app.frame.contains(button(app, "flight.settings").frame))
            captureRotatedScreen("ipad-" + name)
        }
    }
    // App-only snapshots crop landscape to portrait bounds. This suite
    // uses a disposable simulator showing only the synthetic fixture.
    private func captureRotatedScreen(_ name: String) {
        let shot = XCTAttachment(data: XCUIScreen.main.screenshot().pngRepresentation,
                                 uniformTypeIdentifier: "public.png")
        shot.name = "flight-" + name
        shot.lifetime = .keepAlways
        add(shot)
    }
    func open(_ args: String...) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = args
        app.launch()
        // Active states intentionally hide Settings. Wait for the relevant
        // view rather than requiring a hidden control in their AX tree.
        if !args.contains("--test-preview") {
            XCTAssertTrue(app.buttons["flight.settings"].firstMatch.waitForExistence(timeout: 12))
        }
        return app
    }
    @discardableResult
    func button(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        let element = app.buttons[name].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 6), name)
        if !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable && element.isEnabled, name)
        return element
    }
    func visible(_ app: XCUIApplication, _ text: String, _ why: String = "") {
        XCTAssertTrue(app.staticTexts[text].firstMatch.waitForExistence(timeout: 8), why.isEmpty ? text : why)
    }
    func capture(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(data: app.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        image.name = "flight-" + name
        image.lifetime = .keepAlways
        add(image)
    }
    /// Coming back during a call is for answering. Only Stop ends it.
    func testAnsweringDuringCall() {
        let app = open("--test-paired", "--test-signed-in", "--test-preview", "asking")
        visible(app, "Allow this step?")
        XCTAssertTrue(app.staticTexts["flight.ask"].label.contains("Send “Running ten minutes late” to Sam"))
        button(app, "flight.deny")
        button(app, "flight.stop")
        capture(app, "asking")
        button(app, "flight.allow").tap()
        visible(app, "You said yes.")
        button(app, "flight.stop")
        app.terminate()

        let talk = open("--test-paired", "--test-signed-in", "--test-preview", "question")
        defer { talk.terminate() }
        visible(talk, "I’m listening")
        XCTAssertTrue(talk.staticTexts["flight.said"].label.hasSuffix("Which one should I book?"))
        let field = talk.descendants(matching: .any)["flight.reply"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        XCTAssertFalse(talk.buttons["flight.send"].isEnabled)
        capture(talk, "question")
        field.tap()
        field.typeText("The later one")
        button(talk, "flight.send").tap()
        visible(talk, "You wrote: The later one")
        button(talk, "flight.stop").tap()
        button(talk, "flight.start")
    }

    func testPairingRecovery() {
        // A previous test may have finished setup. Start paired but unfinished
        // so the automatic check actually runs in any test order.
        let app=open("--test-paired","--test-signed-in","--test-repair","--test-missing","--test-preview","paired")
        defer {app.terminate()}
        // The check runs by itself when setup isn't finished.
        visible(app,"Pair this \(device) again")
        button(app,"flight.repair")
        capture(app,"reconnect")
        button(app,"flight.repair").tap()
        visible(app,"Controls verified")
        button(app,"flight.finish")
        XCTAssertFalse(app.buttons["flight.start"].exists)
    }
    /// A failure names itself, says what to do and offers a private report.
    func testFaultExplainsItself() {
        // Begin after setup even when run alone. Otherwise the automatic
        // first check consumes the one simulated failure before Settings opens.
        let app=open("--test-paired","--test-signed-in","--test-not-found","--test-preview","ready")
        defer {app.terminate()}
        button(app,"flight.settings").tap()
        revealSettingsRow(app, "flight.guide")
        button(app,"flight.guide").tap()
        button(app,"flight.verify").tap()
        visible(app,"Controls aren’t running")
        XCTAssertTrue(app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH %@","Step 1. Check that Developer Mode is on")).firstMatch.waitForExistence(timeout:6))
        let details=button(app,"flight.fault.details")
        XCTAssertTrue(details.label.contains("MD-31"))
        XCTAssertGreaterThanOrEqual(details.frame.height,44)
        capture(app,"fault")
        details.tap()
        let report=app.staticTexts["flight.fault.report"].firstMatch
        XCTAssertTrue(report.waitForExistence(timeout:6))
        XCTAssertTrue(report.label.contains("greeting no-answer port 49152"))
        XCTAssertTrue(app.buttons["flight.fault.guide"].exists || app.links["flight.fault.guide"].exists)
        button(app,"flight.fault.share")
        button(app,"flight.fault.copy").tap()
        XCTAssertTrue(app.buttons["Copied"].firstMatch.waitForExistence(timeout:4))
        capture(app,"report")
        button(app,"flight.fault.done").tap()
        button(app,"flight.verify").tap()
        visible(app,"Controls verified")
        XCTAssertFalse(app.buttons["flight.fault.details"].exists)
    }
    func testGuestPairingAndAccountEntry() {
        let app = open()
        defer { app.terminate() }
        visible(app,"Your \(device), by voice")
        XCTAssertFalse(app.buttons["flight.start"].exists)
        button(app,"flight.pair")
        capture(app,"guest")
        button(app,"flight.help").tap()
        button(app,"flight.done")
        capture(app,"help")
        button(app,"flight.done").tap()
        button(app,"flight.pair").tap()
        visible(app,"Controls verified")
        button(app,"flight.connect")
        visible(app,"Connect ChatGPT to use Skydive.")
        visible(app,"Independent app. Sign-in may say Codex.")
        XCTAssertFalse(app.buttons["test.closeLogin"].exists)
        capture(app,"connect")
        // The other account explains itself before anything opens.
        button(app,"flight.connect.other").tap()
        button(app,"router.connect")
        capture(app,"openrouter")
        button(app,"router.done").tap()
        button(app,"flight.connect").tap()
        button(app,"test.closeLogin").tap()
        button(app,"flight.connect")
        XCTAssertFalse(app.buttons["flight.start"].exists)
    }
    func testControlSettings() {
        let app = open("--test-paired", "--test-signed-in", "-flight.edition", "Night")
        defer { app.terminate() }
        button(app, "flight.settings").tap()
        revealSettingsRow(app, "flight.control")
        let row = button(app, "flight.control")
        XCTAssertTrue(row.label.contains("Control Center"))
        XCTAssertGreaterThanOrEqual(row.frame.height, 43.99)
        row.tap()
        let steps = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Share Entire Screen with the microphone on'")).firstMatch
        XCTAssertTrue(steps.waitForExistence(timeout: 6))
        capture(app, "control-settings")
        row.tap()
        visible(app, "Replace another VPN")
        XCTAssertFalse(app.buttons["flight.stop"].exists)
    }
    func testKeyboardChoice() {
        let app = open("--test-paired", "--test-signed-in", "-flight.edition", "Night")
        defer { app.terminate() }
        button(app, "flight.settings").tap()
        revealSettingsRow(app, "flight.keyboard")
        button(app, "flight.keyboard").tap()
        capture(app, "keyboard-list")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Turkish")
        button(app, "Turkish Q (PC)")
        capture(app, "keyboard-search")
        button(app, "Turkish Q (PC)").tap()
        XCTAssertTrue(button(app, "flight.keyboard").label.contains("Turkish Q (PC)"))
        button(app, "flight.keyboard").tap()
        button(app, "On-screen keyboard").tap()
        XCTAssertTrue(button(app, "flight.keyboard").label.contains("On-screen keyboard"))
    }

    /// The choice, what it means and the model behind it have to agree.
    func testChoosingYourAI() {
        let app = open("--test-paired", "--test-signed-in")
        button(app, "flight.settings").tap()
        button(app, "settings.brain").tap()
        visible(app, "OpenAI hears you and sees your screen.")
        capture(app, "ai-skydive")
        button(app, "ai.mix").tap()
        visible(app, "Balanced")
        capture(app, "ai-mix")
        app.sliders["ai.tradeoff"].adjust(toNormalizedSliderPosition: 0)
        visible(app, "Fastest")
        app.sliders["ai.tradeoff"].adjust(toNormalizedSliderPosition: 1)
        visible(app, "Most careful")
        app.swipeUp()
        capture(app, "ai-mix-lower")
        button(app, "ai.hands").tap()
        visible(app, "Tested on an iPhone screen")
        capture(app, "ai-models")
        app.navigationBars["Sees and taps"].buttons.firstMatch.tap()
        button(app, "ai.advanced").tap()
        button(app, "ai.model.test").tap()
        let elapsed = 1.2.formatted(.number.precision(.fractionLength(1)))
        visible(app, "Hit the target in \(elapsed) s.")
        capture(app, "ai-advanced")
        // Half a sentence of JSON is left out rather than sent.
        let json = app.descendants(matching: .any)["ai.json"].firstMatch
        for _ in 0..<3 where !json.isHittable { app.swipeUp() }
        json.tap()
        json.typeText("{\"top_p\":")
        visible(app, "Not valid JSON yet, so it’s left out.")
        json.typeText("0.9}")
        XCTAssertTrue(app.staticTexts["Not valid JSON yet, so it’s left out."].waitForNonExistence(timeout: 4))
        app.swipeDown()
        app.swipeUp()
        capture(app, "ai-advanced-lower")
        app.navigationBars["Advanced"].buttons.firstMatch.tap()
        visible(app, "1 changed")
        button(app, "ai.done").tap()
        visible(app, "Your own mix with Claude Opus 5.6")
        capture(app, "ai-settings")
    }
    // A full swipe in the iPad sheet can place the target under its
    // translucent navigation bar even while XCTest reports it as hittable.
    private func revealSettingsRow(_ app: XCUIApplication, _ name: String) {
        let scroll = app.scrollViews.containing(.button, identifier: name).firstMatch
        let row = app.buttons[name].firstMatch
        let bar = app.navigationBars["Settings"].firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 10))
        XCTAssertTrue(bar.waitForExistence(timeout: 6))
        // The iPhone row is near the end. Avoid a sustained touch over
        // a setup action while scrolling to the exercise.
        if name == "flight.eval" && device == "iPhone" {
            for _ in 0..<3 {
                if row.frame.maxY < scroll.frame.maxY && row.isHittable { break }
                scroll.swipeUp(velocity:.fast)
            }
            let exposed = NSPredicate { _,_ in
                row.isHittable && row.frame.minY > bar.frame.maxY && row.frame.maxY < scroll.frame.maxY
            }
            expectation(for:exposed,evaluatedWith:row)
            waitForExpectations(timeout:8)
            return
        }
        // Keep the speed explanation on screen with its buttons.
        let bottom: CGFloat = name.hasPrefix("speed.") ? 80 : 18
        for attempt in 0...7 {
            let top = bar.frame.maxY + 8
            if row.frame.minY > top && row.frame.maxY < scroll.frame.maxY - bottom && row.isHittable { return }
            if attempt == 7 { break }
            let down = row.frame.minY <= top
            let from = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: down ? 0.40 : 0.73))
            let to = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: down ? 0.73 : 0.40))
            from.press(forDuration: 0.08, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.35)
        }
        XCTFail("Could not fully expose " + name + " in Settings")
    }
    func testForegroundTouch() {
        // A previous signed-in test can leave completedSetup set. Exercise
        // the same unfinished setup and automatic check in every test order.
        let app = open("--test-paired","--test-preview","paired")
        defer { app.terminate() }
        button(app,"flight.connect")
        button(app,"flight.settings").tap()
        revealSettingsRow(app, "flight.test")
        button(app,"flight.test")
        capture(app,"settings")
        button(app,"flight.test").tap()
        button(app,"Test one tap")
        capture(app,"tap")
        button(app,"Test one tap").tap()
        visible(app,"No verified tap","A positive transport response is not an actual tap")
        button(app,"Test one tap").tap()
        visible(app,"Testing")
        button(app,"Cancel").tap()
        visible(app,"Test stopped")
        button(app,"Test one tap").tap()
        visible(app,"Testing")
        app.images["Local touch target"].firstMatch.tap()
        visible(app,"Touch verified","Only the actual event can confirm")
        capture(app,"target")
        app.navigationBars["Test one tap"].buttons.firstMatch.tap()
        // Setup checked the controls by itself when the app opened.
        button(app,"flight.connect")
    }
    func testCheckCannotStartSharing() {
        let app = open("--test-paired","--test-signed-in")
        defer { app.terminate() }
        if app.buttons["flight.skip"].exists { button(app,"flight.skip").tap() }
        button(app,"flight.settings").tap()
        revealSettingsRow(app, "flight.check")
        button(app,"flight.check").tap()
        visible(app,"Controls verified")
        button(app,"flight.start")
        XCTAssertFalse(app.buttons["flight.stop"].exists)
        XCTAssertFalse(app.staticTexts["Share your screen"].exists)
    }
    func testIntentHandoff() {
        // Incomplete setup must not queue a start, even if setup just finished.
        let setup = open("--test-paired","--test-signed-in","--test-preview","ready","--test-intent-setup")
        button(setup,"flight.start")
        XCTAssertFalse(setup.buttons["flight.stop"].exists)
        setup.terminate()
        let active = open("--test-paired","--test-signed-in","--test-preview","listening","--test-intent-start")
        button(active,"flight.stop")
        active.terminate()
        let app = open("--test-paired","--test-signed-in","--test-preview","ready","--test-intent-start")
        defer { app.terminate() }
        visible(app,"Share your screen")
        button(app,"flight.stop").tap()
        button(app,"flight.start")
    }
    func testErrorRecoveryAndSharingCancel() {
        let app = open("--test-paired","--test-signed-in","--test-error")
        defer { app.terminate() }
        if app.buttons["flight.skip"].exists { button(app,"flight.skip").tap() }
        if app.buttons["flight.dismiss"].exists {button(app,"flight.dismiss").tap()}
        visible(app,"Ready when you are")
        button(app,"flight.start")
        capture(app,"ready")
        button(app,"flight.start").tap()
        visible(app,"Share your screen")
        capture(app,"sharing")
        let settings = app.buttons["flight.settings"].firstMatch
        XCTAssertTrue(!settings.exists || !settings.isHittable)
        button(app,"flight.stop").tap()
        button(app,"flight.start")
    }
}
