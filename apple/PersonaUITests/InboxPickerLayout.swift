#if os(iOS)
import CryptoKit
import XCTest

extension InboxHandOffPickerTests {
    @MainActor func testDrawerBoundsAndBothPreviewOrders() throws {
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
        let target = app.buttons["handoff-target"]
        XCTAssertTrue(target.waitForExistence(timeout: 20))
        captureInboxLooks(app, name: "bar")
        target.tap()
        let more = app.buttons["handoff-more"]
        let back = app.buttons["handoff-back"]
        let chats = app.buttons["对话"].firstMatch
        let agents = app.buttons["Agent"].firstMatch
        let screen = app.frame

        func checkDrawer() {
            XCTAssertTrue(more.waitForExistence(timeout: 5))
            XCTAssertTrue(more.wait(for: \.isEnabled, toEqual: true, timeout: 10))
            XCTAssertTrue(more.isHittable)
            XCTAssertTrue(chats.isHittable && agents.isHittable)
            print("Inbox layout screen=\(screen) tabs=\(chats.frame) more=\(more.frame)")
            // Measure the controls, since SwiftUI does not expose the detent itself to XCTest.
            XCTAssertGreaterThan(chats.frame.midY, screen.minY + screen.height * 0.4)
            XCTAssertLessThan(chats.frame.midY, screen.minY + screen.height * 0.7)
            XCTAssertLessThanOrEqual(more.frame.maxY, screen.maxY)
            XCTAssertGreaterThan(more.frame.midY, screen.minY + screen.height * 0.8)
        }

        func preview(_ prefix: String, _ names: [String], next: String) {
            func row(_ name: String) -> XCUIElement {
                app.buttons.matching(NSPredicate(format: "label CONTAINS %@", prefix + name)).firstMatch
            }
            XCTAssertTrue(row(names[0]).waitForExistence(timeout: 10))
            captureInboxLooks(app, name: prefix == "Topic " ? "chats" : "agents")
            let rows = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", prefix))
            // A lazy List may not create its last cells until the drawer expands.
            if !row(names[4]).exists || !row(names[4]).isHittable {
                row(names[0]).swipeUp()
                XCTAssertTrue(row(names[4]).waitForExistence(timeout: 5))
            }
            let labels = rows.allElementsBoundByIndex.map { $0.label }
            print("Inbox preview \(prefix) \(labels)")
            XCTAssertEqual(labels.count, names.count)
            for (label, name) in zip(labels, names) { XCTAssertTrue(label.contains(prefix + name)) }
            more.tap()
            XCTAssertTrue(back.waitForExistence(timeout: 5))
            XCTAssertTrue(row(next).waitForExistence(timeout: 5))
            captureInboxLooks(app, name: prefix == "Topic " ? "more-chats" : "more-agents")
            XCTAssertLessThan(back.frame.midY, screen.minY + screen.height * 0.25)
            for name in names { XCTAssertFalse(row(name).exists) }
            back.tap()
            XCTAssertTrue(row(names[0]).waitForExistence(timeout: 5))
        }

        XCTAssertTrue(chats.waitForExistence(timeout: 5))
        chats.tap()
        checkDrawer()
        agents.tap()
        XCTAssertTrue(app.buttons["handoff-new-agent"].waitForExistence(timeout: 5))
        checkDrawer()
        chats.tap()
        preview("Topic ", ["7", "6", "1", "2", "3"], next: "4")
        agents.tap()
        preview("Worker ", ["15", "14", "01", "02", "03"], next: "04")
    }
}
extension XCTestCase {
    /// Opt in only on clean simulators with synthetic Inbox fixtures. Keep the images in the local test result.
    @MainActor func captureInboxLooks(_ app: XCUIApplication, name: String) {
        guard ProcessInfo.processInfo.environment["INBOX_PICKER_LOOKS"] == "1" else { return }
        let device = XCUIDevice.shared
        let original = device.appearance
        defer { device.appearance = original }
        for appearance in [XCUIDevice.Appearance.light, .dark] {
            device.appearance = appearance
            sleep(1)
            XCTAssertEqual(device.appearance, appearance)
            let look = appearance == .dark ? "dark" : "light"
            let png = app.screenshot().pngRepresentation
            let shot = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            shot.name = "inbox-\(name)-\(look)"
            shot.lifetime = .keepAlways
            add(shot)
            print("Inbox capture \(name) \(look) bytes=\(png.count) \(SHA256.hash(data: png))")
        }
    }
}
#endif
