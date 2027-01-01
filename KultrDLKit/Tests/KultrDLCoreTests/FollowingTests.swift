import XCTest
@testable import KultrDLCore

/** The same cases as KultrDL for Android's FollowingTest. */
final class FollowingTests: XCTestCase {
    private let today = Day(year: 2026, month: 12, day: 22)
    private let daftPunk = FollowedArtist(id: "deezer:27", name: "Daft Punk", pictureUrl: "p", at: 5)
    private let justice = FollowedArtist(id: "deezer:70", name: "Justice", at: 6)

    private struct Offline: Error {}

    private func release(_ title: String, _ date: String?, _ type: String = "album", by artist: String? = nil, id: String? = nil) -> TrackCollection {
        TrackCollection(id: id ?? "deezer:album:\(title)", source: .deezer, kind: .album, title: title, subtitle: artist, releaseDate: date, recordType: type)
    }

    func testChecksKeepOnlyWhatIsRecentAndLeaveFailuresOut() async {
        let checked = await Following.check([daftPunk, justice], now: 99, today: today) { [self] artist in
            if artist.id == "deezer:70" { throw Offline() }
            return [release("Tomorrow", "2026-12-23"), release("New", "2026-12-01"), release("Edge", "2026-09-13"), release("Old", "2026-09-12"), release("No date", nil)]
        }
        XCTAssertEqual(checked["deezer:27"]?.at, 99)
        XCTAssertEqual(checked["deezer:27"]?.releases.map(\.title), ["Tomorrow", "New", "Edge"])
        XCTAssertNil(checked["deezer:70"], "an artist that couldn't be asked about is tried again")
    }

    func testNewReleasesAreNewestFirstAndEachOnce() {
        let checked = [
            "deezer:27": ReleaseCheck(at: 1, releases: [
                release("Upcoming", "2027-01-15"),
                release("Album", "2026-12-10"),
                release("Album (Deluxe Edition)", "2026-12-10", id: "deezer:album:2"),
                release("Too old", "2026-11-01"),
            ]),
            "deezer:70": ReleaseCheck(at: 1, releases: [
                release("Song", "2026-12-20", "single"),
                release("Together", "2026-12-15", "ep", by: "Justice"),
            ]),
            "deezer:99": ReleaseCheck(at: 1, releases: [release("Not followed any more", "2026-12-21")]),
        ]
        let picks = Following.newReleases([daftPunk, justice], checked: checked, windowDays: 30, today: today)
        XCTAssertEqual(picks.map(\.collection.title), ["Song", "Together", "Album"])
        XCTAssertEqual(picks.map(\.reason), ["Single", "EP", "Album"])
        XCTAssertEqual(picks.map(\.artist), ["Justice", "Justice", "Daft Punk"])
        XCTAssertEqual(picks[0].collection.subtitle, "Justice", "the artist fills in for a release that doesn't name one")
        XCTAssertEqual(picks[2].key, Keys.album("Daft Punk", "Album"))
        XCTAssertEqual(Following.newReleases([daftPunk], checked: checked, windowDays: 90, today: today).map(\.collection.title), ["Album", "Too old"])
    }

    /** Deezer lists "Our Time" (album 771455261) under each of its three artists, without naming any. */
    func testAReleaseByThreeArtistsFollowedComesOnce() {
        let guetta = FollowedArtist(id: "deezer:542", name: "David Guetta", at: 1)
        let garrix = FollowedArtist(id: "deezer:3968561", name: "Martin Garrix", at: 2)
        let afrojack = FollowedArtist(id: "deezer:232463", name: "Afrojack", at: 3)
        let all = [guetta, garrix, afrojack]
        let song = release("Our Time", "2026-12-18", "single", id: "deezer:album:771455261")
        let checked = [
            guetta.id: ReleaseCheck(at: 1, releases: [song]),
            garrix.id: ReleaseCheck(at: 1, releases: [song, release("Solo", "2026-12-04", "single")]),
            afrojack.id: ReleaseCheck(at: 1, releases: [song]),
        ]
        let picks = Following.newReleases(all, checked: checked, windowDays: 30, today: today)
        XCTAssertEqual(picks.map(\.collection.title), ["Our Time", "Solo"])
        XCTAssertEqual(picks.map(\.credit), ["David Guetta, Martin Garrix, Afrojack", "Martin Garrix"])
        XCTAssertEqual(picks[0].artist, "David Guetta")
        XCTAssertTrue(picks[0].marks.contains(Keys.album("Afrojack", "Our Time")))
        // "Not interested" under one artist, as until 1.7.3, or by the release itself: it's gone under all of them.
        for dismissed in [Keys.album("Martin Garrix", "Our Time"), song.id] {
            let left = Following.newReleases(all, checked: checked, windowDays: 30, rules: Rules(dismissed: [dismissed]), today: today)
            XCTAssertEqual(left.map(\.collection.title), ["Solo"])
        }
        // Following only one of them still shows it.
        XCTAssertEqual(Following.newReleases([afrojack], checked: checked, windowDays: 30, today: today).map(\.credit), ["Afrojack"])
    }

    func testTheSameTitleByTwoArtistsStaysTwoReleases() {
        let checked = [
            daftPunk.id: ReleaseCheck(at: 1, releases: [release("Home", "2026-12-18", "single", id: "deezer:album:1")]),
            justice.id: ReleaseCheck(at: 1, releases: [release("Home", "2026-12-18", "single", id: "deezer:album:2")]),
        ]
        let picks = Following.newReleases([daftPunk, justice], checked: checked, windowDays: 30, today: today)
        XCTAssertEqual(picks.map(\.credit), ["Daft Punk", "Justice"])
    }

    /** As with "Thank You (Not So Bad)": Dimitri Vegas & Like Mike have it twice, Tiësto only the second one. */
    func testAnExplicitAndACleanVersionByTwoArtistsAreOneRelease() {
        let one = release("Thank You", "2026-12-18", "single", id: "deezer:album:571241571")
        let two = release("Thank You", "2026-12-18", "single", id: "deezer:album:513421571")
        let checked = [daftPunk.id: ReleaseCheck(at: 1, releases: [two]), justice.id: ReleaseCheck(at: 1, releases: [one, two])]
        for order in [[daftPunk, justice], [justice, daftPunk]] {
            let picks = Following.newReleases(order, checked: checked, windowDays: 30, today: today)
            XCTAssertEqual(picks.map(\.credit), [order.map(\.name).joined(separator: ", ")])
        }
    }

    func testDismissedAlbumsAndBlockedArtistsAreLeftOut() {
        let checked = ["deezer:70": ReleaseCheck(at: 1, releases: [
            release("Song", "2026-12-20", "single"),
            release("With someone", "2026-12-19", "single", by: "Justice, Drake"),
            release("Kept", "2026-12-18"),
        ])]
        let rules = Rules(blocks: ArtistBlocks(["Drake"]), dismissed: [Keys.album("Justice", "Song")], excludedGenres: ["Electro"])
        XCTAssertEqual(Following.newReleases([justice], checked: checked, windowDays: 30, rules: rules, today: today).map(\.collection.title), ["Kept"])
    }

    func testTheSameArtistInBothCatalogues() {
        XCTAssertTrue(daftPunk.isSame(ArtistRef(id: "deezer:27", name: "Daft Punk (renamed)")))
        XCTAssertTrue(daftPunk.isSame(ArtistRef(id: "apple:5468295", name: "DAFT PUNK")))
        XCTAssertFalse(daftPunk.isSame(ArtistRef(id: "deezer:999", name: "Daft Punk")), "another artist of the same name")
        XCTAssertFalse(daftPunk.isSame(ArtistRef(id: "apple:1", name: "Justice")))
    }

    func testDiscographyShowsAnAlbumListedTwiceOnce() {
        let page = Following.discography([
            release("Homework", "1997-01-20", id: "a"),
            release("Discovery", "2001-03-12", id: "b"),
            release("Discovery", "2001-03-12", id: "b-clean"),
            release("One More Time", "2000-11-13", "single", id: "c"),
            release("Alive", "1997-05-01", "ep", id: "d"),
            release("Musique", "2006-03-29", "compile", id: "e"),
        ])
        XCTAssertEqual(page.albums.map(\.id), ["b", "a"])
        XCTAssertEqual(page.singles.map(\.id), ["c", "d"])
        XCTAssertEqual(page.compilations.map(\.id), ["e"])
    }

    func testArtistsWorthShowingForASearch() {
        let found = [
            ArtistRef(id: "deezer:27", name: "Daft Punk", fans: 4_500_000),
            ArtistRef(id: "deezer:1", name: "One More Time", fans: 12),
            ArtistRef(id: "deezer:2", name: "Daft Punk Tribute Band", fans: 3),
            ArtistRef(id: "deezer:3", name: "Punk", fans: 40),
        ]
        XCTAssertEqual(Following.matching(found, "daft p").map(\.id), ["deezer:27"])
        XCTAssertEqual(Following.matching(found, "Daft Punk one more time").map(\.id), ["deezer:27"])
        XCTAssertEqual(Following.matching(found, "one more time").map(\.id), ["deezer:1"], "an exact name always shows")
        XCTAssertEqual(Following.matching(found, "get lucky"), [])
        XCTAssertEqual(Following.matching([ArtistRef(id: "apple:5", name: "Daft Punk")], "daft").map(\.id), ["apple:5"], "Apple Music doesn't count fans")
        XCTAssertEqual(Following.matching(found, "  "), [])
    }

    func testFollowedArtistsMoveBetweenThePhones() throws {
        let android = #"[{"id":"deezer:27","name":"Daft Punk","pictureUrl":"p","at":5},{"id":"apple:1","name":"Air"}]"#
        let read = try JSONDecoder().decode([FollowedArtist].self, from: Data(android.utf8))
        XCTAssertEqual(read, [daftPunk, FollowedArtist(id: "apple:1", name: "Air", at: 0)])
        XCTAssertEqual(try JSONDecoder().decode([FollowedArtist].self, from: JSONEncoder().encode(read)), read)
    }

    func testHowManyFans() {
        XCTAssertEqual(Format.short(0), "0")
        XCTAssertEqual(Format.short(950), "950")
        XCTAssertEqual(Format.short(1000), "1K")
        XCTAssertEqual(Format.short(12_345), "12.3K")
        XCTAssertEqual(Format.short(123_456), "123K")
        XCTAssertEqual(Format.short(4_500_000), "4.5M")
    }
}
