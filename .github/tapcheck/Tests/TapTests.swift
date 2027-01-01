import UserNotifications
import XCTest

/** Temporary: the same tap in the list and on the Lock Screen, on an alert of an app that isn't KultrDL (this test's own). */
final class TapTests: XCTestCase {
    private let iOS = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private final class Ear: NSObject, UNUserNotificationCenterDelegate {
        var heard = 0
        func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
            heard += 1
            done()
        }
    }
    private let ear = Ear()
    private var alerts: XCUIElementQuery { iOS.buttons.matching(identifier: "NotificationShortLookView") }

    private func post() {
        let center = UNUserNotificationCenter.current()
        center.delegate = ear
        center.requestAuthorization(options: [.alert]) { ok, _ in
            let content = UNMutableNotificationContent()
            content.title = "Control"; content.body = "Tap me"
            center.add(UNNotificationRequest(identifier: "control", content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 6, repeats: false)))
        }
        let allow = iOS.buttons["Allow"].firstMatch
        if allow.waitForExistence(timeout: 5) { allow.tap() }
    }
    private func heard(_ what: String) -> Bool {
        for _ in 0..<12 where ear.heard == 0 { RunLoop.current.run(until: Date().addingTimeInterval(0.5)) }
        print("TAPCHECK \(what): \(ear.heard > 0 ? "opened" : "nothing")")
        return ear.heard > 0
    }

    func testBanner() {
        post(); XCUIDevice.shared.press(.home)
        XCTAssertTrue(alerts.firstMatch.waitForExistence(timeout: 30))
        alerts.firstMatch.tap()
        XCTAssertTrue(heard("control, banner"))
    }
    func testList() {
        post(); XCUIDevice.shared.press(.home)
        XCTAssertTrue(alerts.firstMatch.waitForExistence(timeout: 30))
        sleep(9)
        iOS.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0)).press(forDuration: 0.1, thenDragTo: iOS.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.9)))
        XCTAssertTrue(alerts.firstMatch.waitForExistence(timeout: 10))
        sleep(2)
        alerts.firstMatch.tap()
        XCTAssertTrue(heard("control, list"))
    }
}
