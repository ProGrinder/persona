import XCTest

/// The Hand to AI sheet of an item page (#2121): after an item from one sender goes to a New Chat, the next item from that
/// sender opens the sheet with New Chat chosen and marked Last time. Against scripts/mock/mock_hub.py with
/// MOCK_INBOX_EVENTS=legacy MOCK_EVENT_MUTES=1 (items without event fields open the page with the action bar and this sheet;
/// the two system notifications share a sender), `TEST_RUNNER_PERSONA_MOCK_HUB`; `TEST_RUNNER_PERSONA_SHOTS` saves the
/// screenshot, `TEST_RUNNER_PERSONA_SHOTS_APPEARANCE` only names it.
final class InboxHandOffSheetTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func testTheSheetStartsWhereTheSenderWentLastTime() throws {
        let hub = try mockHub()
        let app = XCUIApplication()
        open(app, hub, item: "mail:a1:ci:77")
        let target = app.buttons["handoff-target"]
        XCTAssertTrue(target.waitForExistence(timeout: 20), inboxControls(app))
        openInboxDrawer(app, timeout: 20)
        let newChat = inboxChoice(app, "handoff-new", "新对话")
        XCTAssertFalse(lastTime(app).exists, "Last time before anything went from this sender")
        newChat.tap()
        XCTAssertTrue(app.buttons["handoff-more"].waitForNonExistence(timeout: 5), inboxControls(app))
        XCTAssertEqual(target.value as? String, "新对话", inboxControls(app))
        app.buttons["发送"].tap()
        XCTAssertTrue(app.buttons["发送"].waitForNonExistence(timeout: 15), inboxControls(app))
        app.terminate()

        withInboxLooks { app, look in
            checkRestored(app, hub: hub, look: look)
        }
    }

    @MainActor private func checkRestored(_ app: XCUIApplication, hub: String, look: String?) {
        open(app, hub, item: "mail:a1:notice:110")
        let again = app.buttons["handoff-target"]
        XCTAssertTrue(again.waitForExistence(timeout: 20), inboxControls(app))
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "上次"), object: again)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 5), .completed, inboxControls(app))
        openInboxDrawer(app)
        let selected = inboxChoice(app, "handoff-new", "新对话")
        shot(app, "sheet-last-time")
        captureInboxLook(app, look: look, name: "sheet-picker")
        XCTAssertTrue(selected.isSelected, inboxControls(app))
    }

    @MainActor func testChoosingInTheSheetLeavesTheInstructionsUnsent() throws {
        let hub = try mockHub()
        withInboxLooks { app, look in
            checkDraft(app, hub: hub, look: look)
        }
    }

    @MainActor private func checkDraft(_ app: XCUIApplication, hub: String, look: String?) {
        open(app, hub, item: "mail:a1:ci:77")
        let field = app.descendants(matching: .any)["handoff-instruction"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), inboxControls(app))
        captureInboxLook(app, look: look, name: "sheet")
        field.tap()
        field.typeText("Keep my instructions")
        openInboxDrawer(app)
        inboxChoice(app, "handoff-main", "主对话").tap()
        XCTAssertTrue(app.buttons["handoff-more"].waitForNonExistence(timeout: 5), inboxControls(app))
        XCTAssertEqual(app.buttons["handoff-target"].value as? String, "主对话", inboxControls(app))
        XCTAssertTrue(field.waitForExistence(timeout: 5), inboxControls(app))
        XCTAssertTrue((field.value as? String)?.contains("Keep my instructions") == true, inboxControls(app))
        XCTAssertTrue(app.buttons["发送"].exists, inboxControls(app))
    }

    // MARK: - Helpers

    /// The Last time chip, on its own or folded into its row's label.
    @MainActor private func lastTime(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "上次")).firstMatch
    }

    @MainActor private func open(_ app: XCUIApplication, _ hub: String, item: String) {
        let pair = "persona://pair?url=" + hub.addingPercentEncoding(withAllowedCharacters: .alphanumerics)! + "&token=mock"
        app.launchArguments += ["-pairURL", pair, "-tab", "mail", "-inbox.kind", "", "-inbox.source", "",
                                "-openInboxItem", item, "-showInboxAction", "handoff"]
        app.launchPinned()
        acceptIconAlert()
    }

    private func mockHub() throws -> String {
        guard let hub = ProcessInfo.processInfo.environment["PERSONA_MOCK_HUB"] else {
            throw XCTSkip("needs scripts/mock/mock_hub.py with MOCK_INBOX_EVENTS=legacy MOCK_EVENT_MUTES=1 (PERSONA_MOCK_HUB)")
        }
        return hub
    }

    @MainActor private func shot(_ app: XCUIApplication, _ name: String) {
        let png = app.screenshot().pngRepresentation
        let a = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        let env = ProcessInfo.processInfo.environment
        if let dir = env["PERSONA_SHOTS"] {
            let look = env["PERSONA_SHOTS_APPEARANCE"].map { "-" + $0 } ?? ""
            try? png.write(to: URL(fileURLWithPath: dir).appending(path: "handoff-\(name)-\(UITestStyle.name)\(look).png"))
        }
    }
}
