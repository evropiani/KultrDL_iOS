import Foundation

/**
 * An artist the user follows: which artist the catalogue means ("deezer:27",
 * so two artists of the same name stay apart) and since when. The same JSON
 * as KultrDL for Android, so it moves with backups.
 */
public struct FollowedArtist: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var pictureUrl: String?
    /** Followed since, in milliseconds since 1970. */
    public var at: Int64

    public init(id: String, name: String, pictureUrl: String? = nil, at: Int64) {
        self.id = id
        self.name = name
        self.pictureUrl = pictureUrl
        self.at = at
    }

    public init(_ artist: ArtistRef, at: Int64) {
        self.init(id: artist.id, name: artist.name, pictureUrl: artist.pictureUrl, at: at)
    }

    enum CodingKeys: String, CodingKey { case id, name, pictureUrl, at }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        pictureUrl = (try? c.decodeIfPresent(String.self, forKey: .pictureUrl)) ?? nil
        at = (try? c.decodeIfPresent(Int64.self, forKey: .at)) ?? 0
    }

    public var ref: ArtistRef { ArtistRef(id: id, name: name, pictureUrl: pictureUrl) }

    /** The same artist: the same entry in a catalogue, or the same name in the other one (Deezer and Apple Music). */
    public func isSame(_ artist: ArtistRef) -> Bool {
        if id == artist.id { return true }
        return Following.catalogue(id) != Following.catalogue(artist.id) && Credits.key(name) == Credits.key(artist.name)
    }
}

/** A followed artist's recent releases, and when they were last asked for. */
public struct ReleaseCheck: Codable, Hashable, Sendable {
    /** Milliseconds since 1970. */
    public var at: Int64
    public var releases: [TrackCollection]

    public init(at: Int64, releases: [TrackCollection]) {
        self.at = at
        self.releases = releases
    }
}

/** What artists the user follows have released. */
public enum Following {
    /** Releases are kept this long: the longest "Counts as new for" (3 months), and a little more. */
    public static let keepDays = 100

    /** "deezer" or "apple". */
    public static func catalogue(_ id: String) -> Substring { id.prefix { $0 != ":" } }

    /**
     * Asks for the releases of every artist, a few at a time. Artists that
     * couldn't be asked about are missing from the answer, so what was known
     * about them stays and they are tried again next time.
     */
    public static func check(
        _ artists: [FollowedArtist],
        now: Int64,
        today: Day = .today(),
        log: @escaping @Sendable (String) -> Void = { _ in },
        releases: @escaping @Sendable (ArtistRef) async throws -> [TrackCollection]
    ) async -> [String: ReleaseCheck] {
        let from = today.adding(days: -keepDays)
        let gate = AsyncGate(4)
        let answers = await parallelMap(artists) { artist -> (String, ReleaseCheck)? in
            await gate.acquire()
            defer { gate.release() }
            if Task.isCancelled { return nil }
            do {
                let recent = try await releases(artist.ref).filter { c in Day(c.releaseDate).map { $0 >= from } ?? false }
                return (artist.id, ReleaseCheck(at: now, releases: recent))
            } catch {
                log("\(artist.name): \(error.localizedDescription)")
                return nil
            }
        }
        return Dictionary(answers.compactMap { $0 }, uniquingKeysWith: { a, _ in a })
    }

    /**
     * The new releases of the artists followed, newest first, each once (a
     * deluxe edition out the same day is the same album). Albums marked "not
     * interested" and artists blocked are left out.
     */
    public static func newReleases(
        _ artists: [FollowedArtist],
        checked: [String: ReleaseCheck],
        windowDays: Int,
        rules: Rules = Rules(),
        today: Day = .today()
    ) -> [Pick] {
        let from = today.adding(days: -windowDays)
        let until = today.adding(days: 1)
        var found: [(date: Day, order: Int, pick: Pick)] = []
        for artist in artists {
            for c in checked[artist.id]?.releases ?? [] {
                guard let date = Day(c.releaseDate), date >= from, date <= until else { continue }
                let pick = self.pick(c, artist: artist.name)
                if rules.dismissed.contains(pick.key) || rules.blocks.blocks(pick.collection) { continue }
                found.append((date, found.count, pick))
            }
        }
        found.sort { a, b in a.date != b.date ? a.date > b.date : a.order < b.order }
        return found.map(\.pick).distinct { $0.key }
    }

    /** A release as a pick: "Album", "EP" or "Single" by its artist. */
    public static func pick(_ release: TrackCollection, artist: String) -> Pick {
        var c = release
        c.subtitle = c.subtitle ?? artist
        return Pick(c, artist: artist, reason: Discovery.kindLabel(c.recordType), key: Keys.album(c.subtitle, c.title))
    }

    /** Everything an artist released, for their page: the same album listed twice (explicit and clean) shows once. */
    public static func discography(_ releases: [TrackCollection]) -> (albums: [TrackCollection], singles: [TrackCollection], compilations: [TrackCollection]) {
        let all = releases
            .sorted { ($0.releaseDate ?? "") > ($1.releaseDate ?? "") }
            .distinct { "\($0.recordType ?? "album")|\($0.title.lowercased())|\($0.releaseDate ?? "")" }
        return (
            all.filter { ($0.recordType ?? "album") == "album" },
            all.filter { $0.recordType == "single" || $0.recordType == "ep" },
            all.filter { $0.recordType == "compile" }
        )
    }

    /**
     * The artists worth showing for a search: named like it ("daft p"), or
     * named in it ("daft punk one more time") when enough people know them —
     * otherwise every song title turns up a band of that name.
     */
    public static func matching(_ artists: [ArtistRef], _ query: String, limit: Int = 8) -> [ArtistRef] {
        let q = Credits.key(query)
        guard !q.isEmpty else { return [] }
        let found = artists.filter { artist in
            let name = Credits.key(artist.name)
            if name.isEmpty { return false }
            if name == q { return true }
            let known = catalogue(artist.id) != "deezer" || artist.fans >= 1000
            if name.hasPrefix(q) || " \(name)".contains(" \(q)") { return known || artist.fans >= 50 }
            return known && " \(q) ".contains(" \(name) ")
        }
        return Array(found.distinct { $0.id }.prefix(limit))
    }
}
