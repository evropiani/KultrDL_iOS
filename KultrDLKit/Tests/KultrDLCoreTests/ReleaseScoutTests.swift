import XCTest
@testable import KultrDLCore

/** The same cases as KultrDL for Android's ReleaseScoutTest. */
final class ReleaseScoutTests: XCTestCase {
    private let hour: Int64 = 3_600_000
    private let now: Int64 = 1_790_000_000_000

    private struct Offline: Error {}

    private func artists(_ n: Int) -> [ArtistScore] {
        (0..<n).map { ArtistScore(key: "a\($0)", name: "A\($0)", score: Double(n - $0), genres: []) }
    }

    func testEveryoneIsAskedAboutTheFirstTime() {
        XCTAssertEqual(ReleaseScout.due(artists(120), asked: [:], now: now).map(\.key), (0..<120).map { "a\($0)" })
        XCTAssertEqual(ReleaseScout.due(artists(500), asked: [:], now: now).count, ReleaseScout.most)
    }

    func testTheMostPlayedDailyAndTheOthersEveryThreeDays() {
        let all = artists(80)
        let yesterday = Dictionary(uniqueKeysWithValues: all.map { ($0.key, now - 21 * hour) })
        XCTAssertEqual(ReleaseScout.due(all, asked: yesterday, now: now).map(\.key), (0..<ReleaseScout.daily).map { "a\($0)" })
        let earlier = Dictionary(uniqueKeysWithValues: all.map { ($0.key, now - 70 * hour) })
        XCTAssertEqual(ReleaseScout.due(all, asked: earlier, now: now).count, 80)
        let justNow = Dictionary(uniqueKeysWithValues: all.map { ($0.key, now - hour) })
        XCTAssertTrue(ReleaseScout.due(all, asked: justNow, now: now).isEmpty)
    }

    func testAmongTheOthersWhoeverWaitedLongestComesFirst() {
        let all = artists(53)
        var asked = Dictionary(uniqueKeysWithValues: all.map { ($0.key, now) })
        asked["a50"] = now - 70 * hour
        asked["a51"] = now - 90 * hour
        asked["a52"] = nil
        XCTAssertEqual(ReleaseScout.due(all, asked: asked, now: now).map(\.key), ["a52", "a51", "a50"])
    }

    func testAskingAnswersPerArtist() async {
        let lookups = Counter()
        let answer = await ReleaseScout.ask(
            artists(5),
            refs: ["a0": ArtistRef(id: "deezer:0", name: "A0")],
            now: now,
            today: Day(year: 2026, month: 12, day: 22),
            find: { name in
                await lookups.add()
                if name == "A1" { return nil }
                if name == "A2" { throw Offline() }
                return ArtistRef(id: "deezer:\(name.dropFirst())", name: name)
            },
            releases: { ref in
                if ref.id == "deezer:3" { throw Offline() }
                return [
                    TrackCollection(id: "n", source: .deezer, kind: .album, title: "New", releaseDate: "2026-12-20"),
                    TrackCollection(id: "o", source: .deezer, kind: .album, title: "Old", releaseDate: "2025-12-20"),
                ]
            }
        )
        let asked = await lookups.count
        XCTAssertEqual(asked, 4, "who is known already isn't looked up")
        XCTAssertEqual(answer.unknown, ["a1"])
        XCTAssertEqual(Set(answer.refs.keys), ["a0", "a3", "a4"])
        XCTAssertEqual(Set(answer.checked.keys), ["a0", "a4"], "what failed is asked again")
        XCTAssertEqual(answer.checked["a0"], ReleaseCheck(at: now, releases: [TrackCollection(id: "n", source: .deezer, kind: .album, title: "New", releaseDate: "2026-12-20")]))
    }

    func testMergingKeepsTheNewestAndEachOnce() {
        func pick(_ title: String, _ date: String) -> Pick {
            Following.pick(TrackCollection(id: title + date, source: .deezer, kind: .album, title: title, releaseDate: date), artist: "A")
        }
        let merged = ReleaseScout.merge([pick("X", "2026-12-20"), pick("Y", "2026-12-01")], [pick("Z", "2026-12-21"), pick("X (Deluxe Edition)", "2026-12-20")])
        XCTAssertEqual(merged.map(\.collection.title), ["Z", "X", "Y"])
        XCTAssertEqual(ReleaseScout.merge([], merged, limit: 2).map(\.collection.title), ["Z", "X"])
    }

    func testAReleaseFoundUnderAnotherOfItsArtistsLaterStaysOne() {
        func single(_ id: String, _ title: String) -> TrackCollection {
            TrackCollection(id: "deezer:album:\(id)", source: .deezer, kind: .album, title: title, releaseDate: "2026-12-20", recordType: "single")
        }
        let song = single("771455261", "Our Time")
        var page: [Pick] = []
        for artist in ["David Guetta", "Martin Garrix", "Afrojack", "Martin Garrix"] {
            page = ReleaseScout.merge(page, [Following.pick(song, artist: artist)])
        }
        XCTAssertEqual(page.map(\.credit), ["David Guetta, Martin Garrix, Afrojack"])
        // Shown in one section, it isn't repeated in the next.
        let others = [Following.pick(song, artist: "Afrojack"), Following.pick(single("2", "Another"), artist: "Afrojack")]
        XCTAssertEqual(others.without(page).map(\.collection.title), ["Another"])
    }

    private actor Counter {
        private(set) var count = 0
        func add() { count += 1 }
    }
}
