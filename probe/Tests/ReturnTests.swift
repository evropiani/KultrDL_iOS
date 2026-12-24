import XCTest

/** Coming back to KultrDL while music plays, a link that comes in, a paused song, and the switch. */
final class ReturnTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private lazy var out = URL(fileURLWithPath: env["SHOTS"] ?? "/tmp/probe")
    private lazy var app = XCUIApplication(bundleIdentifier: env["TARGET"]!)
    private var said = ""
    private var failures = 0

    private func say(_ text: String) {
        said += "RETURN \(text)\n"
        try? said.write(to: out.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
    }
    private func shot(_ step: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: out.appendingPathComponent("return-\(step).png"))
    }
    private func check(_ what: String, _ is_: Bool, _ wanted: Bool) {
        if is_ != wanted { failures += 1 }
        say("\(is_ == wanted ? "ok  " : "FAIL") \(what): \(is_) (wanted \(wanted))")
    }
    private func open() -> Bool { app.buttons["Close player"].firstMatch.waitForExistence(timeout: 4) }
    private func away() { XCUIDevice.shared.press(.home); sleep(4) }
    private func back() { app.activate(); sleep(2) }
    private func close() { app.buttons["Close player"].firstMatch.tap(); sleep(2) }
    private func link(_ link: String) {
        XCUIDevice.shared.system.open(URL(string: link)!)
        let ask = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"]
        if ask.waitForExistence(timeout: 4) { ask.tap() }
        sleep(4)
    }

    func testReturn() throws {
        app.activate()
        sleep(2)
        shot("01-before")
        check("player open before leaving", open(), false)
        away(); back(); shot("02-back")
        check("player open after coming back", open(), true)
        close(); shot("03-closed")
        check("player open after closing it", open(), false)

        away(); link("kultrdl://open?q=blender"); shot("04-link")
        check("player open after a link", open(), false)
        away(); back()
        check("player open after coming back again", open(), true)
        away(); link("kultrdl://open?q=blender"); shot("05-link-again")
        check("player open after a link, with it open before", open(), false)

        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Home'")).firstMatch.tap(); sleep(2)
        let pause = app.buttons["Pause"].firstMatch
        if pause.waitForExistence(timeout: 4) { pause.tap() } else { say("no Pause button"); failures += 1 }
        sleep(1); away(); back(); shot("06-paused")
        check("player open after coming back with the song paused", open(), false)
        app.buttons["Play"].firstMatch.tap(); sleep(1)

        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Settings'")).firstMatch.tap(); sleep(2)
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Playback'")).firstMatch.tap(); sleep(2)
        let toggle = app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Open on the player'")).firstMatch
        shot("07-settings")
        check("the switch is there", toggle.waitForExistence(timeout: 4), true)
        if toggle.exists {
            if toggle.switches.firstMatch.exists { toggle.switches.firstMatch.tap() } else { toggle.tap() }
            sleep(1)
            say("the switch is now \(toggle.value ?? "?")")
            away(); back(); shot("08-switched-off")
            check("player open with the switch off", open(), false)
        }
        XCTAssertEqual(failures, 0)
    }
}
