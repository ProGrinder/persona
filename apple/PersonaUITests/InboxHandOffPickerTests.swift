#if os(iOS)
import XCTest

/// Run with Fixtures/inbox_destinations_hub.py and a clean simulator. Only that fixture
/// accepts this queue request and reports the session attached to its synthetic receipt.
final class InboxHandOffPickerTests: XCTestCase {
    private struct Log: Decodable {
        let sessions: [[String: String]]
        let polls: Int
    }

    @MainActor func testSearchOffersAndFollowTheOriginalReceipt() async throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        guard let url = env["PERSONA_INBOX_DESTINATIONS"], let hub = URL(string: url),
              hub.scheme == "http", hub.host == "127.0.0.1", hub.port != nil else {
            throw XCTSkip("Requires the dedicated inbox destinations fixture")
        }
        let app = XCUIApplication()
        let pair = "persona://pair?url=" + url.addingPercentEncoding(withAllowedCharacters: .alphanumerics)! + "&token=mock"
        app.launchArguments = ["-pairURL", pair, "-tab", "mail", "-inbox.kind", "", "-inbox.source", "",
                               "-openInboxItem", "lark:oc_demo1:100"]
        app.launchPinned()
        acceptIconAlert()

        func row(_ title: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        }
        func more() -> XCUIElement {
            let button = app.buttons["handoff-more"]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            XCTAssertTrue(button.wait(for: \.isEnabled, toEqual: true, timeout: 10))
            button.tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            return search
        }
        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }
        func log() async throws -> Log {
            let (data, _) = try await URLSession.shared.data(from: hub.appending(path: "mock/inbox-destinations"))
            return try JSONDecoder().decode(Log.self, from: data)
        }

        let field = app.textFields["handoff-field"]
        let target = app.buttons["handoff-target"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("Keep this")
        openInboxDrawer(app)
        XCTAssertTrue(row("Topic 7").waitForExistence(timeout: 10))
        XCTAssertLessThan(row("Topic 7").frame.minY, row("Topic 6").frame.minY)
        capture("pinned-chats")
        let filter = more()
        XCTAssertTrue(row("Topic 4").waitForExistence(timeout: 5))
        XCTAssertTrue(row("Topic 5").exists)
        XCTAssertFalse(row("Topic 7").exists)
        filter.tap()
        filter.typeText("Blocked")
        for (name, reason) in [("archived", "已归档"), ("stopped", "已停止"), ("read_only", "只读")] {
            let disabled = row("Blocked " + name)
            XCTAssertTrue(disabled.waitForExistence(timeout: 5))
            XCTAssertFalse(disabled.isEnabled)
            XCTAssertTrue(disabled.label.contains(reason))
        }
        capture("unavailable")
        app.buttons["handoff-back"].tap()
        let agents = app.buttons["Agent"].firstMatch
        XCTAssertTrue(agents.waitForExistence(timeout: 5))
        agents.tap()
        XCTAssertTrue(row("Worker 15").waitForExistence(timeout: 10))
        XCTAssertLessThan(row("Worker 15").frame.minY, row("Worker 14").frame.minY)
        let workers = more()
        workers.tap()
        workers.typeText("Worker 13")
        let older = row("Worker 13")
        XCTAssertTrue(older.waitForExistence(timeout: 5))
        older.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(target.value as? String, "Worker 13")
        XCTAssertEqual(field.value as? String, "Keep this")

        openInboxDrawer(app)
        let chats = app.buttons["对话"].firstMatch
        XCTAssertTrue(chats.waitForExistence(timeout: 5))
        chats.tap()
        XCTAssertTrue(row("Topic 7").waitForExistence(timeout: 10))
        let history = more()
        history.tap()
        history.typeText("lapis")
        let hit = row("Topic 7")
        XCTAssertTrue(hit.waitForExistence(timeout: 10))
        XCTAssertFalse(row("Topic 8").exists)
        capture("history-hit")
        hit.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(target.value as? String, "Topic 7")
        XCTAssertEqual(field.value as? String, "Keep this")
        let before = try await log()
        XCTAssertTrue(before.sessions.isEmpty)
        app.buttons["handoff-send"].tap()
        XCTAssertTrue(app.buttons["toast-secondary"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["已交给Topic 7"].waitForExistence(timeout: 15))
        let after = try await log()
        XCTAssertEqual(after.sessions, [["machine_id": "server", "session_id": "ch-7"]])
        XCTAssertEqual(after.polls, 1)
    }
}
#endif
