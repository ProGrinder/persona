#if os(iOS)
import CryptoKit
import UIKit
import XCTest

extension InboxHandOffPickerTests {
    @MainActor func testDrawerBoundsAndBothPreviewOrders() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        guard let url = env["PERSONA_INBOX_DESTINATIONS"], let hub = URL(string: url),
              hub.scheme == "http", hub.host == "127.0.0.1", hub.port != nil else {
            throw XCTSkip("Requires the dedicated inbox destinations fixture")
        }
        withInboxLooks { app, look in
            checkLayout(app, url: url, look: look)
        }
    }

    @MainActor private func checkLayout(_ app: XCUIApplication, url: String, look: String?) {
        let pair = "persona://pair?url=" + url.addingPercentEncoding(withAllowedCharacters: .alphanumerics)! + "&token=mock"
        app.launchArguments += ["-pairURL", pair, "-tab", "mail", "-inbox.kind", "", "-inbox.source", "",
                                "-openInboxItem", "lark:oc_demo1:100"]
        app.launchPinned()
        acceptIconAlert()
        let target = app.buttons["handoff-target"]
        XCTAssertTrue(target.waitForExistence(timeout: 20))
        captureInboxLook(app, look: look, name: "bar")
        openInboxDrawer(app)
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
            captureInboxLook(app, look: look, name: prefix == "Topic " ? "chats" : "agents")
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
            captureInboxLook(app, look: look, name: prefix == "Topic " ? "more-chats" : "more-agents")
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
    /// Launch with the app's own window override. A changed device setting alone does not prove
    /// an already presented sheet has redrawn. Only repeat read-only UI steps, never a send.
    @MainActor func withInboxLooks(_ inspect: (XCUIApplication, String?) -> Void) {
        guard ProcessInfo.processInfo.environment["INBOX_PICKER_LOOKS"] == "1" else {
            inspect(XCUIApplication(), nil)
            return
        }
        let device = XCUIDevice.shared
        let original = device.appearance
        defer { device.appearance = original }
        for appearance in [XCUIDevice.Appearance.light, .dark] {
            device.appearance = appearance
            let look = appearance == .dark ? "dark" : "light"
            let app = XCUIApplication()
            app.launchArguments += ["-ui.scheme", look, "-showSameIcon", "YES"]
            inspect(app, look)
            app.terminate()
        }
    }

    @MainActor func captureInboxLook(_ app: XCUIApplication, look: String?, name: String) {
        guard let look else { return }
        XCTAssertEqual(XCUIDevice.shared.appearance, look == "dark" ? .dark : .light)
        let image = app.screenshot()
        let png = image.pngRepresentation
        let shot = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        shot.name = "inbox-\(name)-\(look)"
        shot.lifetime = .keepAlways
        add(shot)
        print("Inbox capture \(name) \(look) bytes=\(png.count) \(SHA256.hash(data: png))")

        // Sample inside the drawer, away from the dimmed page and the home indicator.
        // Report at teardown so a bad capture cannot hide an interaction failure.
        let level = inboxBrightness(image.image.cgImage)
        print("Inbox brightness \(name) \(look) median=\(level)")
        if !(look == "dark" ? (0...95).contains(level) : (160...255).contains(level)) {
            addTeardownBlock { XCTFail("Inbox appearance mismatch: \(name) \(look)") }
        }
    }

    private func inboxBrightness(_ image: CGImage?) -> Int {
        guard let image else { return -1 }
        let band = CGRect(x: 0, y: image.height * 6 / 10, width: image.width, height: image.height * 3 / 10)
        guard let crop = image.cropping(to: band) else { return -1 }
        var samples = [UInt8](repeating: 0, count: 32 * 32)
        return samples.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) -> Int in
            guard let context = CGContext(data: buffer.baseAddress, width: 32, height: 32, bitsPerComponent: 8,
                                          bytesPerRow: 32, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return -1 }
            context.draw(crop, in: CGRect(x: 0, y: 0, width: 32, height: 32))
            return Int(buffer.sorted()[buffer.count / 2])
        }
    }
}
#endif
