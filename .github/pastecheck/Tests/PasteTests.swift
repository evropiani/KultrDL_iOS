import UIKit
import UniformTypeIdentifiers
import XCTest

/**
 * Taps the real Paste button on KultrDL's Home with links copied the ways
 * other apps copy them. The button only works for a real tap and what was
 * copied by another app, so nothing short of a UI test shows whether it does.
 */
final class PasteTests: XCTestCase {
    private let link = "https://open.spotify.com/track/2cGxRwrMyEAp8dEbuZaVv6"

    override func setUp() {
        continueAfterFailure = true
    }

    /** Safari's share sheet and most apps' "Copy link": a URL and nothing else. */
    func testLinkCopiedAsURL() throws {
        try check("url") { UIPasteboard.general.url = URL(string: self.link) }
    }

    /** Apps that copy the link as text (Spotify, the address bar). */
    func testLinkCopiedAsText() throws {
        try check("text") { UIPasteboard.general.string = self.link }
    }

    func testLinkCopiedAsBoth() throws {
        try check("both") {
            UIPasteboard.general.setItems([[UTType.url.identifier: URL(string: self.link)!, UTType.utf8PlainText.identifier: self.link]])
        }
    }

    /** "Listen to this…" with the link in it, as share texts come. */
    func testLinkInsideAText() throws {
        try check("sentence") { UIPasteboard.general.string = "Listen to this song: \(self.link) 🎵" }
    }

    /**
     * On some iPhones the button brings nothing although a link is copied.
     * KultrDL then asks the clipboard itself, which iOS has the user allow.
     */
    func testButtonBringsNothing() throws {
        try check("nothing handed over", environment: ["KULTRDL_PASTE_NOTHING": "1"]) { UIPasteboard.general.string = self.link }
    }

    private func check(_ name: String, environment: [String: String] = [:], _ copy: () -> Void) throws {
        copy()
        let app = XCUIApplication(bundleIdentifier: "app.kultr.dl")
        app.terminate()
        app.launchEnvironment = environment
        app.launch()
        let button = app.buttons["Paste"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 30), "no Paste button")
        // What's new and announcements would sit on top of it.
        for label in ["Continue", "Close", "Done"] where !button.isHittable {
            let close = app.buttons[label].firstMatch
            if close.exists { close.tap() }
        }
        print("PASTECHECK \(name): button enabled \(button.isEnabled), hittable \(button.isHittable)")
        button.tap()
        let field = app.searchFields.firstMatch
        let refused = app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] 'no link'")).firstMatch
        var outcome = "nothing happened"
        for _ in 0..<40 {
            if refused.exists {
                outcome = "said: \(refused.label)"
                break
            }
            if field.exists, let value = field.value as? String, value.contains("spotify") {
                outcome = "searched for \(value)"
                break
            }
            // iOS asking whether KultrDL may paste would mean the button's own permission wasn't used.
            let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
            if alert.exists, !environment.isEmpty {
                print("PASTECHECK \(name): iOS asked “\(alert.label)”")
                alert.buttons["Allow Paste"].tap()
            } else if alert.exists {
                outcome = "asked: \(alert.label)"
                break
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        print("PASTECHECK \(name): \(outcome)")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "paste-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertEqual(outcome, "searched for \(link)", name)
    }
}
