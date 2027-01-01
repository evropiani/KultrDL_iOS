import XCTest

/**
 * Taps a real new-release alert as it comes down from the top, with KultrDL
 * open, left and closed. iOS hands the tap to KultrDL while it brings it to
 * the front, and a mistake there ends the app before it is on screen, which
 * nothing short of a UI test shows. (In the list and on the Lock Screen the
 * simulator doesn't react to a UI test's taps; iOS hands those over the same way.)
 */
final class TapTests: XCTestCase {
    private let id = ProcessInfo.processInfo.environment["TARGET"] ?? "app.kultr.dl"
    private lazy var app = XCUIApplication(bundleIdentifier: id)
    private let iOS = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /** iOS asks once whether KultrDL may send alerts. */
    private static var asked = false

    override func setUp() {
        continueAfterFailure = true
    }

    func testLeft() throws {
        try check("left") { XCUIDevice.shared.press(.home) }
    }

    func testClosed() throws {
        try check("closed") { self.app.terminate() }
    }

    func testOpen() throws {
        try check("open") {}
    }

    private var alert: XCUIElement {
        iOS.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Tap Check'")).firstMatch
    }

    private func check(_ name: String, _ leave: () -> Void) throws {
        app.terminate()
        app.launchEnvironment = ["KULTRDL_SCREEN": "alert"]
        app.launch()
        let allow = iOS.buttons["Allow"].firstMatch
        if allow.waitForExistence(timeout: Self.asked ? 1 : 8) { allow.tap() }
        Self.asked = true
        sleep(3)
        leave()

        XCTAssertTrue(alert.waitForExistence(timeout: 40), "\(name): no alert came")
        picture("\(name)-alert")
        alert.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        // What becomes of KultrDL in the ten seconds after the tap.
        var seen: [String] = []
        for _ in 0..<40 {
            let now = Self.words(app.state)
            if seen.last != now { seen.append(now) }
            Thread.sleep(forTimeInterval: 0.25)
        }
        // Started from nothing, it can take longer than that on a busy Mac.
        if app.state != .runningForeground, app.wait(for: .runningForeground, timeout: 20) {
            sleep(5)
            seen.append(Self.words(app.state))
        }
        let home = app.state == .runningForeground && app.buttons["Paste"].firstMatch.waitForExistence(timeout: 10)
        print("TAPCHECK \(name): \(seen.joined(separator: " > ")); Home \(home ? "shows" : "doesn't show")")
        picture("\(name)-after")
        XCTAssertEqual(app.state, .runningForeground, "\(name): a tap on the alert has to open KultrDL")
        XCTAssertTrue(home, "\(name): and show Home")
    }

    private static func words(_ state: XCUIApplication.State) -> String {
        switch state {
        case .notRunning: "not running"
        case .runningBackground: "in the background"
        case .runningBackgroundSuspended: "suspended"
        case .runningForeground: "in front"
        default: "unknown"
        }
    }

    private func picture(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("tap-\(name.replacingOccurrences(of: ", ", with: "-").replacingOccurrences(of: " ", with: "-")).png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
    }
}
