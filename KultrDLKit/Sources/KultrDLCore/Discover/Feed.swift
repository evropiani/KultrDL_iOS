import Foundation

/** An album or single suggested, and why. */
public struct Pick: Codable, Hashable, Sendable, Identifiable {
    public var collection: TrackCollection
    public var artist: String
    public var reason: String
    public var key: String
    /** Other artists it was found under: Deezer lists a release under everyone on it. nil in pages saved before 1.7.4. */
    public private(set) var others: [String]?

    public var id: String { key }

    public init(_ collection: TrackCollection, artist: String, reason: String, key: String) {
        self.collection = collection
        self.artist = artist
        self.reason = reason
        self.key = key
    }

    public var artists: [String] { [artist] + (others ?? []) }

    /** Who to show it by: "David Guetta, Martin Garrix". */
    public var credit: String { artists.joined(separator: ", ") }

    /** What tells it apart from other releases: its place in the catalogue, and its key under each of its artists. */
    public var marks: Set<String> { Set([key, collection.id] + (others ?? []).map { Keys.album($0, collection.title) }) }

    private mutating func add(_ other: Pick) {
        // "Daft Punk" and "Daft Punk, Julian Casablancas" are one name here.
        func name(_ artist: String) -> String { Credits.key(Keys.primary(artist)) }
        let known = Set(artists.map(name))
        let new = other.artists.filter { !known.contains(name($0)) }
        if !new.isEmpty { others = (others ?? []) + new }
    }

    /**
     * Each release once, where it first stands. One by three artists is in
     * the lists of all three, with nothing but its id to tell; the first is
     * kept and names the others. What is [hidden] under any of its artists
     * is left out altogether.
     */
    public static func once(_ picks: [Pick], hidden: (Pick) -> Bool = { _ in false }) -> [Pick] {
        // Two that share a mark are one release, also when only a third tells (an explicit and a clean version).
        var group = Array(picks.indices)
        var first: [String: Int] = [:]
        for (i, pick) in picks.enumerated() {
            for mark in pick.marks {
                guard let same = first[mark] else {
                    first[mark] = i
                    continue
                }
                let (a, b) = (group[same], group[i])
                if a != b { for k in 0...i where group[k] == max(a, b) { group[k] = min(a, b) } }
            }
        }
        var out: [Pick?] = picks.enumerated().map { group[$0.offset] == $0.offset ? $0.element : nil }
        var gone = Set<Int>()
        for (i, pick) in picks.enumerated() {
            if hidden(pick) { gone.insert(group[i]) }
            out[group[i]]?.add(pick)
        }
        return out.enumerated().compactMap { gone.contains($0.offset) ? nil : $0.element }
    }
}

extension [Pick] {
    /** The ones that aren't [shown] already, not even under another of their artists. */
    public func without(_ shown: [Pick]) -> [Pick] {
        let marks = shown.reduce(into: Set<String>()) { $0.formUnion($1.marks) }
        return filter { $0.marks.isDisjoint(with: marks) }
    }
}

/** A playlist made for the user; [id] stays the same from day to day, so it can be followed. */
public struct Mix: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var tracks: [Track]

    public init(id: String, title: String, subtitle: String, tracks: [Track]) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.tracks = tracks
    }

    public var artworkUrls: [String] { Array(tracks.compactMap(\.artworkUrl).distinct { $0 }.prefix(4)) }

    public func asCollection() -> TrackCollection {
        TrackCollection(
            id: "mix:\(id)",
            source: .web,
            kind: .playlist,
            title: title,
            subtitle: subtitle,
            artworkUrl: artworkUrls.first,
            trackCount: tracks.count,
            tracks: tracks
        )
    }
}

/** Everything on the "For you" page, as last worked out. */
public struct Feed: Codable, Hashable, Sendable {
    /** Milliseconds since 1970. */
    public var builtAt: Int64
    public var releases: [Pick]
    /** New releases by artists like the user's. */
    public var similarReleases: [Pick]
    public var mixes: [Mix]
    public var albums: [Pick]
    public var missing: [Pick]
    public var rediscover: [Track]
    /** The artists the suggestions grew from, most liked first. */
    public var seeds: [String]
    /** Nothing could be fetched; only suggestions from what is on the phone. */
    public var offline: Bool

    public init(
        builtAt: Int64 = 0,
        releases: [Pick] = [],
        similarReleases: [Pick] = [],
        mixes: [Mix] = [],
        albums: [Pick] = [],
        missing: [Pick] = [],
        rediscover: [Track] = [],
        seeds: [String] = [],
        offline: Bool = false
    ) {
        self.builtAt = builtAt
        self.releases = releases
        self.similarReleases = similarReleases
        self.mixes = mixes
        self.albums = albums
        self.missing = missing
        self.rediscover = rediscover
        self.seeds = seeds
        self.offline = offline
    }

    enum CodingKeys: String, CodingKey { case builtAt, releases, similarReleases, mixes, albums, missing, rediscover, seeds, offline }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        builtAt = try c.decodeIfPresent(Int64.self, forKey: .builtAt) ?? 0
        releases = try c.decodeIfPresent([Pick].self, forKey: .releases) ?? []
        similarReleases = try c.decodeIfPresent([Pick].self, forKey: .similarReleases) ?? []
        mixes = try c.decodeIfPresent([Mix].self, forKey: .mixes) ?? []
        albums = try c.decodeIfPresent([Pick].self, forKey: .albums) ?? []
        missing = try c.decodeIfPresent([Pick].self, forKey: .missing) ?? []
        rediscover = try c.decodeIfPresent([Track].self, forKey: .rediscover) ?? []
        seeds = try c.decodeIfPresent([String].self, forKey: .seeds) ?? []
        offline = try c.decodeIfPresent(Bool.self, forKey: .offline) ?? false
    }

    public var isEmpty: Bool { releases.isEmpty && similarReleases.isEmpty && mixes.isEmpty && albums.isEmpty && missing.isEmpty && rediscover.isEmpty }

    /** The same feed with anything now blocked or dismissed left out (and each release once: pages saved before 1.7.4 have one per artist). */
    public func filtered(_ rules: Rules) -> Feed {
        var f = self
        f.releases = Pick.once(releases, hidden: rules.hides).filter { rules.allows($0) }
        f.similarReleases = Pick.once(similarReleases, hidden: rules.hides).filter { rules.allows($0) }
        f.albums = albums.filter { rules.allows($0) }
        f.missing = missing.filter { rules.allows($0) }
        f.mixes = mixes.map { m in
            var m = m
            m.tracks = m.tracks.filter { rules.allows($0) }
            return m
        }.filter { !$0.tracks.isEmpty }
        f.rediscover = rediscover.filter { rules.allows($0) }
        return f
    }
}

/** Stable keys for "not interested": the same song or album from any source gets the same key. */
public enum Keys {
    private static let edition = Rx(#"(?i)\s*[(\[][^)\]]*(deluxe|edition|expanded|anniversary|bonus|explicit|clean|version|remaster)[^)\]]*[)\]]"#)

    public static func primary(_ artist: String?) -> String {
        let a = artist ?? ""
        return TextTools.splitArtists(a).first ?? a
    }

    public static func albumTitle(_ title: String) -> String { TextTools.coreTitle(edition.replace(title, with: "")) }

    public static func artist(_ name: String) -> String { "artist:" + Credits.key(name) }

    public static func album(_ artist: String?, _ title: String) -> String {
        "album:" + Credits.key(primary(artist)) + "|" + albumTitle(title)
    }

    public static func track(_ artist: String, _ title: String) -> String {
        "track:" + Credits.key(primary(artist)) + "|" + TextTools.coreTitle(title)
    }
}

/** What the user already has: files on the phone, Navidrome, and the KultrDL library. */
public struct Owned: Sendable {
    private let albums: Set<String>
    private let songs: Set<String>
    private let artists: Set<String>

    public static let none = Builder().build()

    public var isEmpty: Bool { songs.isEmpty && albums.isEmpty }

    public func hasAlbum(_ artist: String?, _ title: String) -> Bool { albums.contains(Keys.album(artist, title)) }

    public func hasSong(_ artist: String, _ title: String) -> Bool { songs.contains(Keys.track(artist, title)) }

    public func hasArtist(_ name: String) -> Bool {
        artists.contains(Credits.key(name)) || artists.contains(Credits.key(Keys.primary(name)))
    }

    public var songCount: Int { songs.count }

    public final class Builder {
        private var albums = Set<String>()
        private var songs = Set<String>()
        private var artists = Set<String>()

        public init() {}

        @discardableResult
        public func add(_ artist: String, _ title: String, album: String? = nil, albumArtist: String? = nil) -> Builder {
            if !title.trimmed().isEmpty { songs.insert(Keys.track(artist, title)) }
            if let album, !album.trimmed().isEmpty {
                let by = albumArtist.flatMap { $0.trimmed().isEmpty ? nil : $0 } ?? artist
                albums.insert(Keys.album(by, album))
            }
            Credits.main(artist).forEach { artists.insert(Credits.key($0)) }
            if let albumArtist { Credits.main(albumArtist).forEach { artists.insert(Credits.key($0)) } }
            return self
        }

        public func build() -> Owned { Owned(albums: albums, songs: songs, artists: artists) }
    }
}

/**
 * What must never be suggested: blocked artists (and songs they are on),
 * anything marked "not interested", and genres left out.
 */
public struct Rules: Sendable {
    public let blocks: ArtistBlocks
    public let dismissed: Set<String>
    /** Each artist's genres (by [Credits.key]), as far as they are known. */
    public let artistGenres: [String: [String]]
    private let excluded: Set<String>

    public init(
        blocks: ArtistBlocks = .none,
        dismissed: Set<String> = [],
        excludedGenres: [String] = [],
        artistGenres: [String: [String]] = [:]
    ) {
        self.blocks = blocks
        self.dismissed = dismissed
        self.artistGenres = artistGenres
        excluded = Set(excludedGenres.map { Taste.genreName($0).lowercased() })
    }

    private init(blocks: ArtistBlocks, dismissed: Set<String>, excluded: Set<String>, artistGenres: [String: [String]]) {
        self.blocks = blocks
        self.dismissed = dismissed
        self.excluded = excluded
        self.artistGenres = artistGenres
    }

    public func withGenres(_ more: [String: [String]]) -> Rules {
        Rules(blocks: blocks, dismissed: dismissed, excluded: excluded, artistGenres: artistGenres.merging(more) { _, new in new })
    }

    private func excludedGenre(_ genre: String?) -> Bool {
        guard let genre else { return false }
        return excluded.contains(Taste.genreName(genre).lowercased())
    }

    private func excludedArtist(_ name: String) -> Bool {
        if excluded.isEmpty { return false }
        guard let genres = artistGenres[Credits.key(name)] ?? artistGenres[Credits.key(Keys.primary(name))] else { return false }
        return genres.first.map(excludedGenre) == true
    }

    public func allowsArtist(_ name: String) -> Bool {
        !blocks.blocksArtist(name) && !dismissed.contains(Keys.artist(name)) && !excludedArtist(name)
    }

    public func allows(_ track: Track) -> Bool {
        !blocks.blocks(track) &&
            !dismissed.contains(Keys.track(track.artist, track.title)) &&
            !dismissed.contains(Keys.artist(Keys.primary(track.artist))) &&
            !excludedGenre(track.genre) && !excludedArtist(track.artist)
    }

    public func allows(_ collection: TrackCollection) -> Bool {
        let artist = collection.subtitle ?? ""
        return !blocks.blocks(collection) &&
            !dismissed.contains(Keys.album(artist, collection.title)) &&
            (artist.isEmpty || allowsArtist(artist)) &&
            !excludedGenre(collection.genre)
    }

    /** Marked "not interested", under any of its artists, or by someone blocked. */
    public func hides(_ pick: Pick) -> Bool {
        !pick.marks.isDisjoint(with: dismissed) || blocks.blocks(pick.collection) || pick.artists.contains { blocks.blocksArtist($0) }
    }

    public func allows(_ pick: Pick) -> Bool { !hides(pick) && allows(pick.collection) }
}
