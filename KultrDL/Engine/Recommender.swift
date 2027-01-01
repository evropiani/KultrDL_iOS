import BackgroundTasks
import Foundation
import KultrDLCore
import Observation
import UIKit
import UserNotifications

/**
 * Recommendations: learns what the user likes from KultrDL's own history
 * (plays, skips, hearts, saves, downloads, playlists), the music on the
 * phone, their Navidrome server, Last.fm and ListenBrainz, and builds the
 * "For you" page once a day — new releases (with alerts), mixes, albums to
 * try, albums missing from their collection, and old favourites.
 */
@MainActor
@Observable
final class Recommender {
    enum Status: Equatable {
        case idle
        case working(String)
        case failed(String)

        var isWorking: Bool {
            if case .working = self { return true }
            return false
        }
    }

    static let backgroundTaskId = "app.kultr.dl.discover"
    /** A playlist saved from a mix with "Keep updated" has this, plus the mix's id, as its source. */
    static let mixUrl = "kultrdl:mix:"
    private static let hour: Int64 = 3_600_000
    private static let day: Int64 = 24 * hour
    private static let feedFile = "discover-feed.json"
    private static let cacheFile = "discover-cache.json"

    private(set) var status: Status = .idle
    private(set) var raw: Feed?
    private(set) var phoneSongs = 0
    private(set) var navidromeSongs = 0

    @ObservationIgnored private unowned let graph: AppGraph
    @ObservationIgnored private var cache: CacheData
    @ObservationIgnored private var running: Task<Feed, Error>?
    /** What `filteredFeed` was made for. Forgotten whenever `raw` changes: more releases can join a feed built earlier. */
    @ObservationIgnored private var filteredKey: FilterKey?
    @ObservationIgnored private var filteredFeed: Feed?
    @ObservationIgnored private let lastFm: LastFm
    @ObservationIgnored private let listenBrainz: ListenBrainz

    init(graph: AppGraph) {
        self.graph = graph
        let shared = graph.settings.shared
        lastFm = LastFm(http: graph.http, apiKey: { shared.value.lastFmApiKey })
        listenBrainz = ListenBrainz(http: graph.http)
        cache = Storage.load(CacheData.self, Self.cacheFile) ?? CacheData()
        raw = Storage.load(Feed.self, Self.feedFile)
        phoneSongs = cache.phoneSongs
        navidromeSongs = cache.navidromeSongs
    }

    private struct FilterKey: Equatable {
        var builtAt: Int64
        var taste: TasteData
        var genres: [String]
    }

    func rules(_ s: Settings? = nil) -> Rules {
        Rules(blocks: graph.taste.blocks, dismissed: graph.taste.dismissedKeys, excludedGenres: (s ?? graph.settings.settings).excludedGenres)
    }

    /** The feed as last built, without anything blocked or dismissed since. */
    var feed: Feed? {
        guard let raw else { return nil }
        let key = FilterKey(builtAt: raw.builtAt, taste: graph.taste.data, genres: graph.settings.settings.excludedGenres)
        if key == filteredKey, let filteredFeed { return filteredFeed }
        let filtered = raw.filtered(rules())
        filteredKey = key
        filteredFeed = filtered
        return filtered
    }

    /** Rebuild when the feed is more than a day old (on opening Home). */
    func refreshIfStale() {
        let s = graph.settings.settings
        guard s.suggestions, !status.isWorking else { return }
        if nowMs() - (raw?.builtAt ?? 0) >= 20 * Self.hour {
            refreshInBackground()
        } else if cache.scoutLeft > 0, nowMs() - cache.scoutedAt > Self.hour / 6, graph.network.online {
            // The look for new releases was cut short: carry on with the artists left.
            Task { _ = try? await oneAtATime { try await self.scoutAgain() } }
        }
    }

    /** Artists the user plays a lot and doesn't follow yet, to pick from. */
    var artistsToFollow: [ArtistRef] {
        let blocks = graph.taste.blocks
        let known = (raw?.seeds ?? []).compactMap { cache.artists[Credits.key($0)]?.ref }
        return ScreenshotContent.filter(known).filter { !blocks.blocksArtist($0.name) && !graph.follows.isFollowing($0) }.distinct { $0.id }
    }

    func refreshInBackground() {
        Task { _ = try? await refresh() }
    }

    @discardableResult
    func refresh(daily: Bool = false) async throws -> Feed {
        try await oneAtATime { try await self.build(daily: daily) }
    }

    /** One at a time: whoever asks while one runs gets its result. */
    private func oneAtATime(_ work: @escaping @MainActor () async throws -> Feed) async throws -> Feed {
        if let running { return try await running.value }
        let task = Task { @MainActor () async throws -> Feed in try await work() }
        running = task
        defer { running = nil }
        do {
            // Cancelling the caller (the background task running out of time) stops the build too.
            let feed = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            status = .idle
            return feed
        } catch is CancellationError {
            status = .idle
            throw CancellationError()
        } catch {
            status = .failed(describe(error))
            throw error
        }
    }

    // ------------------------------------------------------------ building --

    private func build(daily: Bool) async throws -> Feed {
        let s = graph.settings.settings
        let now = nowMs()
        if s.usePhoneMusic, PhoneMusic.authorized, now - cache.phoneScannedAt > 12 * Self.hour {
            status = .working("Reading the music on this phone")
            _ = await scanPhone()
        }
        let nav = graph.navidrome.config
        if nav.configured, nav.useHistory, now - nav.lastSyncAt > 20 * Self.hour {
            status = .working("Reading your Navidrome")
            _ = try? await syncNavidrome()
        }
        try Task.checkCancellation()

        let learned = await learn(s, now)
        let (prepared, rules, songs, matched, useNavidrome) = (learned.prepared, learned.rules, learned.songs, learned.matched, learned.useNavidrome)
        let extraMixes = await listenBrainzMixes(s.listenBrainzUser)
        print("KultrDL: Recommendations: \(prepared.signalCount) signals; top \(prepared.profile.top(8).map(\.name).joined(separator: ", "))")
        try Task.checkCancellation()

        status = .working("Looking for new music")
        let catalog = graph.catalog
        let shared = graph.settings.shared
        var similar: [SimilarNames] = []
        if lastFm.enabled { similar.append(LastFmSimilar(lastFm: lastFm)) }
        if useNavidrome, let client = graph.navidrome.client(graph.http) {
            var ids: [String: String] = [:]
            for song in songs where song.owner == .navidrome {
                if let id = song.artistId { ids[Credits.key(song.artist)] = id }
            }
            similar.append(NavidromeSimilar(client: client, ids: ids))
        }
        let radio = s.useYouTubeRadio ? Self.radio(catalog, matched: matched) : nil
        let artistCache = ArtistCache(cache.artists)
        let discovery = Discovery(
            directory: CatalogDirectory(deezer: catalog.deezer, apple: catalog.apple, useDeezer: { shared.value.useDeezer }),
            similarNames: similar,
            radio: radio,
            cache: artistCache,
            log: { print("KultrDL: Recommendations: \($0)") }
        )
        let input = Discovery.Input(
            profile: prepared.profile,
            owned: prepared.owned,
            rules: rules,
            familiar: prepared.familiar,
            discover: s.discoverLevel,
            releaseWindowDays: s.releaseWindowDays,
            recent: cache.recent.mapValues(\.releases),
            extraMixes: extraMixes,
            now: now
        )
        let feed = ScreenshotContent.filter(await discovery.build(input))
        try Task.checkCancellation()
        cache.artists = artistCache.snapshot()

        var kept = feed
        if feed.offline, let previous = raw, !previous.offline {
            // Offline: keep the last full feed, with today's offline mixes and rediscoveries.
            kept = previous
            kept.rediscover = feed.rediscover
            if kept.mixes.isEmpty { kept.mixes = feed.mixes }
        }
        raw = kept
        filteredKey = nil
        Storage.save(kept, Self.feedFile)
        var news = unseen(kept, now)
        // Asked when there is something to be told about, while the app is open, rather than at first launch.
        if !kept.releases.isEmpty { askAboutAlerts() }
        updateFollowedMixes(kept)
        saveCache()
        // Then everyone else the user plays. What it finds joins the page as it goes.
        if !kept.offline { news += await scout(learned, s, seeds: kept.seeds) }
        tell(news, s, now)
        saveCache()
        kept = raw ?? kept
        print("KultrDL: Recommendations ready: \(kept.releases.count) new releases, \(kept.mixes.count) mixes, \(kept.albums.count) albums, \(kept.missing.count) missing\(daily ? " (daily)" : "")")
        schedule()
        return kept
    }

    private struct Learned {
        var prepared: Prepared
        var rules: Rules
        var songs: [OwnedSong]
        /** Library songs by id and the recording each plays from. */
        var matched: [String: String]
        var useNavidrome: Bool
    }

    /** What the user likes and has, from everything they did here and elsewhere. */
    private func learn(_ s: Settings, _ now: Int64) async -> Learned {
        status = .working("Learning what you like")
        let useNavidrome = graph.navidrome.config.configured && graph.navidrome.config.useHistory
        let songs = await graph.listening.allSongs().filter { $0.owner == .phone ? s.usePhoneMusic : useNavidrome }
        let known = graph.library.tracks.values.filter { $0.playCount > 0 || $0.favorite || $0.saved || $0.localPath != nil }
        let plays = await graph.listening.plays(since: now - 365 * Self.day)
        let playlists = graph.library.playlists.filter { !($0.sourceUrl?.hasPrefix(Self.mixUrl) ?? false) }
        let feedback = graph.taste.data.feedback
        var outside: [Signal] = []
        if !s.lastFmUser.isEmpty && !s.lastFmApiKey.isEmpty {
            do {
                for a in try await lastFm.topArtists(s.lastFmUser) { outside.append(Signal(a.name, "", log(1 + Double(a.plays)) * 1.5)) }
            } catch {
                print("KultrDL: Last.fm: \(describe(error))")
            }
        }
        if !s.listenBrainzUser.isEmpty {
            do {
                for a in try await listenBrainz.topArtists(s.listenBrainzUser) { outside.append(Signal(a.name, "", log(1 + Double(a.plays)) * 1.5)) }
            } catch {
                print("KultrDL: ListenBrainz: \(describe(error))")
            }
        }
        // Following an artist says as much as "More like this".
        for artist in graph.follows.artists { outside.append(Signal(artist.name, "", 5)) }
        let rules = self.rules(s)
        let matched = Dictionary(known.compactMap { t in t.matchedUrl.map { (t.id, $0) } }, uniquingKeysWith: { a, _ in a })

        // The counting is done off the main thread: a big Navidrome makes it slow.
        let prepared = await Task.detached(priority: .utility) {
            Self.prepare(known: known, songs: songs, plays: plays, playlists: playlists, feedback: feedback, outside: outside, now: now)
        }.value
        return Learned(prepared: prepared, rules: rules, songs: songs, matched: matched, useNavidrome: useNavidrome)
    }

    /** Only the look for new releases, when it was cut short earlier in the day. */
    private func scoutAgain() async throws -> Feed {
        let s = graph.settings.settings
        let now = nowMs()
        let learned = await learn(s, now)
        try Task.checkCancellation()
        let news = await scout(learned, s, seeds: raw?.seeds ?? [])
        tell(news, s, now)
        saveCache()
        return raw ?? Feed()
    }

    /**
     * New releases by the artists the user plays beyond the few the page
     * grows from ([seeds]) and the ones they follow: hundreds, each asked
     * about in turn. Returns what is news. The first time an artist is asked
     * about, what they have out joins the page without an alert.
     */
    private func scout(_ learned: Learned, _ s: Settings, seeds: [String]) async -> [Pick] {
        let now = nowMs()
        let profile = learned.prepared.profile
        let artistCache = ArtistCache(cache.artists)
        cache.unknown = cache.unknown.filter { now - $0.value < 21 * Self.day }
        cache.recent = cache.recent.filter { now - $0.value.at < 30 * Self.day }
        let seedKeys = Set(seeds.map(Credits.key))
        // Without Deezer it is Apple Music, which turns away more than a few requests a minute.
        let most = s.useDeezer ? ReleaseScout.most : 30
        var artists: [ArtistScore] = []
        for artist in profile.artists where artist.score > 0 && artist.solo && !seedKeys.contains(artist.key) {
            if artists.count == most { break }
            if cache.unknown[artist.key] != nil || graph.follows.isFollowing(name: artist.name) || !learned.rules.allowsArtist(artist.name) { continue }
            artists.append(artist)
        }
        let due = ReleaseScout.due(artists, asked: cache.recent.mapValues(\.at), now: now, most: most)
        cache.scoutLeft = due.count
        cache.scoutedAt = now
        guard !due.isEmpty else { return [] }

        let shared = graph.settings.shared
        let directory = CatalogDirectory(deezer: graph.catalog.deezer, apple: graph.catalog.apple, useDeezer: { shared.value.useDeezer })
        var news: [Pick] = []
        var found = 0
        for start in stride(from: 0, to: due.count, by: ReleaseScout.batch) {
            if Task.isCancelled { break }
            status = .working("Looking for new releases by your artists: \(start) of \(due.count)")
            let turn = Array(due[start..<min(due.count, start + ReleaseScout.batch)])
            var refs: [String: ArtistRef] = [:]
            for artist in turn { if case .some(.some(let ref)) = artistCache.lookup(artist.key) { refs[artist.key] = ref } }
            let answer = await ReleaseScout.ask(
                turn, refs: refs, now: now,
                log: { print("KultrDL: New releases: \($0)") },
                find: { try await directory.findQuietly($0) },
                releases: { try await directory.discography($0, gentle: true) }
            )
            // Nobody answered: offline, or turned away. The rest have their turn next time.
            if answer.checked.isEmpty && answer.unknown.isEmpty { break }
            for (key, ref) in answer.refs { artistCache.store(key, ref) }
            for key in answer.unknown { cache.unknown[key] = now }
            let lists = turn.compactMap { a in answer.checked[a.key].map { (a, $0.releases) } }
            let picks = Discovery.newReleases(lists, owned: learned.prepared.owned, rules: learned.rules, windowDays: s.releaseWindowDays)
            let fresh = picks.filter { !cache.saw($0) }
            cache.note(fresh, now)
            news += fresh.filter { pick in pick.artists.contains { cache.recent[Credits.key($0)] != nil } }
            cache.recent.merge(answer.checked) { $1 }
            cache.artists = artistCache.snapshot()
            cache.scoutLeft = max(0, due.count - start - turn.count)
            found += picks.count
            if !picks.isEmpty, var page = raw {
                page.releases = ReleaseScout.merge(page.releases, picks)
                raw = ScreenshotContent.filter(page)
                filteredKey = nil
                if let raw { Storage.save(raw, Self.feedFile) }
            }
            saveCache()
        }
        print("KultrDL: New releases: asked about \(due.count - cache.scoutLeft) of \(due.count) artists beyond the first \(seeds.count); \(found) new releases, \(news.count) since last time")
        return news
    }

    private struct Prepared: Sendable {
        var profile: TasteProfile
        var owned: Owned
        var familiar: [Played]
        var signalCount: Int
    }

    /** Everything the user did, as evidence for their taste; what they own; what they know and can play. */
    nonisolated private static func prepare(
        known: [StoredTrack], songs: [OwnedSong], plays: [PlayRecord], playlists: [Playlist],
        feedback: [FeedbackEntry], outside: [Signal], now: Int64
    ) -> Prepared {
        var signals: [Signal] = []
        let byId = Dictionary(known.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for e in known {
            let t = e.track
            if e.playCount > 0 { signals.append(Signal(t.artist, t.title, Double(e.playCount), e.lastPlayedAt, genre: t.genre)) }
            if e.favorite { signals.append(Signal(t.artist, t.title, 4, nil, genre: t.genre)) }
            if e.saved { signals.append(Signal(t.artist, t.title, 2, nil, genre: t.genre)) }
            if e.localPath != nil { signals.append(Signal(t.artist, t.title, 2.5, nil, genre: t.genre)) }
        }
        for p in plays {
            if p.skipped {
                signals.append(Signal(p.artist, p.title, -0.6, p.startedAt))
            } else if p.completed {
                signals.append(Signal(p.artist, p.title, 0.3, p.startedAt))
            }
        }
        for playlist in playlists {
            for id in playlist.trackIds {
                guard let t = byId[id]?.track else { continue }
                signals.append(Signal(t.artist, t.title, 1, nil, genre: t.genre))
            }
        }
        for song in songs {
            signals.append(Signal(song.artist, song.title, song.owner == .phone ? 0.15 : 0.1, nil, genre: song.genre))
            if song.playCount > 0 {
                signals.append(Signal(song.artist, song.title, Double(song.playCount), song.lastPlayedAt ?? song.addedAt, genre: song.genre))
            }
            if song.starred { signals.append(Signal(song.artist, song.title, 4, nil, genre: song.genre)) }
            if song.rating > 0 { signals.append(Signal(song.artist, song.title, (Double(song.rating) - 2.5) * 1.2, nil, genre: song.genre)) }
        }
        signals += outside
        for f in feedback {
            signals.append(Signal(f.artist, "", f.verdict == .like ? 5 : -1.5, f.at))
        }
        let profile = Taste.build(signals, now: now)

        let owned = Owned.Builder()
        for song in songs { owned.add(song.artist, song.title, album: song.album, albumArtist: song.albumArtist) }
        for e in known where e.localPath != nil || e.favorite || e.saved {
            owned.add(e.track.artist, e.track.title, album: e.track.album, albumArtist: e.track.albumArtist)
        }

        var familiar: [Played] = known.map { e in Played(e.track, plays: e.playCount + (e.favorite ? 3 : 0), lastPlayedAt: e.lastPlayedAt) }
        for song in songs {
            let inApp = byId[song.id]
            let plays = song.playCount + (inApp?.playCount ?? 0) + (song.starred ? 3 : 0)
            let last = max(song.lastPlayedAt ?? 0, inApp?.lastPlayedAt ?? 0)
            familiar.append(Played(song.toTrack(), plays: plays, lastPlayedAt: last > 0 ? last : nil))
        }
        var seen = Set<String>()
        familiar = familiar.filter { seen.insert($0.track.id).inserted }
        familiar = familiar.enumerated().sorted { a, b in
            a.element.plays != b.element.plays ? a.element.plays > b.element.plays : a.offset < b.offset
        }.map(\.element)
        return Prepared(profile: profile, owned: owned.build(), familiar: Array(familiar.prefix(4000)), signalCount: signals.count)
    }

    /** ListenBrainz's newest weekly playlists for the user, one of each kind. */
    private func listenBrainzMixes(_ user: String) async -> [Mix] {
        guard !user.isEmpty else { return [] }
        do {
            var kinds = Set<String>()
            var mixes: [Mix] = []
            for p in try await listenBrainz.createdFor(user) {
                guard let kind = ListenBrainz.kind(p.title), kinds.insert(kind).inserted, kinds.count <= 3 else { continue }
                let tracks = try await listenBrainz.playlist(p.id)
                guard !tracks.isEmpty else { continue }
                let title = p.title.components(separatedBy: " for ").first.flatMap { $0.isEmpty ? nil : $0 } ?? p.title
                mixes.append(Mix(id: "lb-\(kind)", title: title, subtitle: "From ListenBrainz", tracks: tracks))
            }
            return mixes
        } catch {
            print("KultrDL: ListenBrainz playlists: \(describe(error))")
            return []
        }
    }

    /** YouTube Music's station from a song: its own video, or the recording it was matched to. */
    private static func radio(_ catalog: Catalog, matched: [String: String]) -> @Sendable (Track) async throws -> [Track] {
        { (track: Track) async throws -> [Track] in
            let fromYouTube = track.source == .youtubeMusic || track.source == .youtube
            let url: String? = fromYouTube ? track.streamUrl : matched[track.id]
            guard let id = YouTubeMusic.videoId(url) else { return [] }
            let songs = try await catalog.youTubeMusic.radio(id)
            return Array(songs.prefix(25))
        }
    }

    // ------------------------------------------------------------ Karousel --

    /**
     * Karousel's next songs: music like [seeds] (what has been playing, the song
     * now playing first), leaving out [exclude] ([Keys.track] keys of the queue)
     * and whatever played in the last few hours.
     */
    func karousel(seeds: [Track], exclude: Set<String>, count: Int = 10) async -> [Track] {
        let s = graph.settings.settings
        let since = nowMs() - 3 * Self.hour
        let recent = await graph.listening.plays(since: since).map { Keys.track($0.artist, $0.title) }
        let nav = graph.navidrome.config
        let usePhone = s.usePhoneMusic && PhoneMusic.authorized
        let songs = await graph.listening.allSongs().filter { $0.owner == .phone ? usePhone : nav.configured }
        let known = graph.library.tracks.values.filter { $0.favorite || $0.saved || $0.localPath != nil || $0.playCount > 0 }
        // The user's own music, most played first: Karousel's fallback, and what it mixes in.
        var scored: [(Track, Int)] = songs.map { ($0.toTrack(), $0.playCount + ($0.starred ? 3 : 0)) }
        scored += known.map { ($0.track, $0.playCount + ($0.favorite ? 3 : 0)) }
        scored.sort { $0.1 > $1.1 }
        var seen = Set<String>()
        let mine = scored.map(\.0).filter { seen.insert(Keys.track($0.artist, $0.title)).inserted }
        let matched = Dictionary(known.compactMap { t in t.matchedUrl.map { (t.id, $0) } }, uniquingKeysWith: { a, _ in a })
        let shared = graph.settings.shared
        let artistCache = ArtistCache(cache.artists)
        let karousel = Karousel(
            directory: CatalogDirectory(deezer: graph.catalog.deezer, apple: graph.catalog.apple, useDeezer: { shared.value.useDeezer }),
            radio: s.useYouTubeRadio ? Self.radio(graph.catalog, matched: matched) : nil,
            cache: artistCache,
            log: { print("KultrDL: Karousel: \($0)") }
        )
        let next = await karousel.next(Karousel.Input(seeds: seeds, exclude: exclude.union(recent), rules: rules(s), owned: mine, count: count))
        cache.artists = artistCache.snapshot()
        saveCache()
        return next
    }

    // ------------------------------------------------------------- sources --

    @discardableResult
    func scanPhone() async -> Int {
        let songs = await Task.detached(priority: .utility) { PhoneMusic.scan() }.value
        await graph.listening.replace(.phone, songs)
        cache.phoneScannedAt = nowMs()
        cache.phoneSongs = songs.count
        phoneSongs = songs.count
        saveCache()
        print("KultrDL: Phone music: \(songs.count) songs")
        return songs.count
    }

    func forgetPhone() async {
        await graph.listening.replace(.phone, [])
        cache.phoneSongs = 0
        cache.phoneScannedAt = 0
        phoneSongs = 0
        saveCache()
    }

    /** Reads every song on the user's Navidrome, with the signed-in account's play counts, stars and ratings. */
    @discardableResult
    func syncNavidrome() async throws -> String {
        guard let client = graph.navidrome.client(graph.http) else {
            throw KultrError("Navidrome isn't set up, or its password needs entering again.")
        }
        do {
            let info = try await client.ping()
            let admin: Bool? = try? await client.isAdmin()
            let list = try await client.songs()
            let songs = list.map { song in
                OwnedSong(
                    id: "navidrome:\(song.id)", owner: .navidrome, title: song.title, artist: song.artist,
                    album: song.album, albumArtist: song.albumArtist, genre: song.genre, year: song.year,
                    trackNumber: song.track, durationMs: song.durationMs, playCount: song.playCount,
                    lastPlayedAt: song.playedAt, starred: song.starred, rating: song.rating,
                    artworkUrl: song.coverArt.map { client.coverUrl($0) }, streamUrl: client.streamUrl(song.id),
                    artistId: song.artistId, addedAt: nil
                )
            }
            await graph.listening.replace(.navidrome, songs)
            let played = list.filter { $0.playCount > 0 }.count
            let note = "\(Format.count(songs.count, "song")) (\(played) played by \(client.server.username)) from \(info)"
            graph.navidrome.update {
                $0.lastSyncAt = nowMs()
                $0.lastSync = note
                $0.songCount = songs.count
                if $0.username == client.server.username { $0.isAdmin = admin }
            }
            cache.navidromeSongs = songs.count
            navidromeSongs = songs.count
            saveCache()
            print("KultrDL: Navidrome: synced \(note)")
            return note
        } catch {
            graph.navidrome.update { $0.lastSync = "Couldn't sync: \(describe(error))" }
            throw error
        }
    }

    func forgetNavidrome() async {
        await graph.listening.replace(.navidrome, [])
        cache.navidromeSongs = 0
        navidromeSongs = 0
        saveCache()
    }

    /** After downloads reached Navidrome's music folder: have it look for them now. */
    func afterUploads(_ destinations: Set<Destination>) async {
        let c = graph.navidrome.config
        guard let target = c.destination, c.rescan,
              destinations.contains(where: { $0.serverId == target.serverId && $0.folder == target.folder }),
              let client = graph.navidrome.scanClient(graph.http)
        else { return }
        let note: String
        do {
            _ = try await client.startScan()
            note = "Rescan started after downloads"
        } catch let error as Subsonic.SubsonicError where error.code == 50 {
            note = "Couldn't start a rescan: only admins can, and \(client.server.username) isn't one. Add an admin login for rescans"
        } catch {
            note = "Couldn't start a rescan: \(describe(error))"
        }
        print("KultrDL: Navidrome: \(note)")
        graph.navidrome.update { $0.lastScan = note }
    }

    // -------------------------------------------------------------- alerts --

    #if DEBUG
    /** For CI's screenshots: the last notification, and a way to make a release new again. */
    @ObservationIgnored private(set) var lastTold = ""

    func forgetSeen(_ pick: Pick) { for mark in pick.marks { cache.seenReleases[mark] = nil } }

    /** For CI's tap check (.github/tapcheck): an alert like the real ones, [seconds] from now, with KultrDL open, left or closed by then. */
    func tellLater(_ seconds: TimeInterval) {
        notify([Alert(key: "tapcheck", artist: "Tap Check", title: "Tap me", type: "Single")], after: seconds)
    }
    #endif

    /** The feed's releases not seen before, noted as seen. The first time there is nothing to compare with, so nothing to tell. */
    private func unseen(_ feed: Feed, _ now: Int64) -> [Pick] {
        let fresh = feed.releases.filter { !cache.saw($0) }
        let firstRun = !cache.feedSeen
        cache.feedSeen = true
        cache.note(fresh, now)
        cache.seenReleases = cache.seenReleases.filter { now - $0.value < 200 * Self.day }
        return firstRun ? [] : fresh
    }

    /**
     * New releases by artists the user follows, from [Follows]. [known] is
     * everything they have out, so that none of it is told again, by this or
     * by the suggestions — also what was out when they were followed.
     */
    func announce(_ releases: [Pick], known: [Pick]) {
        let now = nowMs()
        let fresh = releases.filter { !cache.saw($0) }
        cache.note(known + fresh, now)
        tell(fresh, graph.settings.settings, now)
        saveCache()
    }

    /** As they come, or gathered for the weekly summary. */
    private func tell(_ fresh: [Pick], _ s: Settings, _ now: Int64) {
        if fresh.isEmpty && cache.pending.isEmpty { return }
        let items = fresh.map { Alert(key: $0.key, artist: $0.artist, title: $0.collection.title, type: $0.reason) }
        switch s.releaseAlerts {
        case .off:
            break
        case .asTheyCome:
            if !items.isEmpty { notify(items) }
        case .weekly:
            var pending = cache.pending
            for item in items where !pending.contains(where: { $0.key == item.key }) { pending.append(item) }
            if now - cache.lastSummaryAt >= 7 * Self.day && !pending.isEmpty {
                notify(pending)
                cache.pending = []
                cache.lastSummaryAt = now
            } else {
                cache.pending = pending
            }
        }
    }

    /** CI's simulator screenshots (Debug builds) leave the permission prompt out of the pictures. */
    private static var takingScreenshots: Bool { ProcessInfo.processInfo.environment["KULTRDL_SCREEN"] != nil }

    /** Asked when there is something to be told about, while the app is open. */
    func askAboutAlerts() {
        guard graph.settings.settings.releaseAlerts != .off, UIApplication.shared.applicationState == .active, !Self.takingScreenshots else { return }
        Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            if settings.authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            }
        }
    }

    private func notify(_ items: [Alert], after seconds: TimeInterval? = nil) {
        let content = UNMutableNotificationContent()
        let followed = items.allSatisfy { graph.follows.isFollowing(name: $0.artist) }
        content.title = items.count == 1 ? "New from \(items[0].artist)" : "\(items.count) new releases from artists you \(followed ? "follow" : "play")"
        content.body = items.count == 1
            ? "\(items[0].title) · \(items[0].type)"
            : items.prefix(5).map { "\($0.artist) – \($0.title)" }.joined(separator: "\n")
        content.sound = .default
        content.userInfo = ["open": "home"]
        // Two of a kind, so that neither takes the other's place when both have news on the same day.
        let trigger = seconds.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
        let request = UNNotificationRequest(identifier: followed ? "followed-releases" : "new-releases", content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request) { error in
            if let error { print("KultrDL: New releases notification: \(error)") }
        }
        print("KultrDL: New releases: \(content.title)")
        #if DEBUG
        lastTold = "\(content.title): \(content.body)"
        #endif
    }

    /** Playlists saved from a mix with "Keep updated" get today's songs. */
    private func updateFollowedMixes(_ feed: Feed) {
        let mixes = Dictionary(feed.mixes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for playlist in graph.library.playlists {
            guard let source = playlist.sourceUrl, source.hasPrefix(Self.mixUrl) else { continue }
            guard let mix = mixes[String(source.dropFirst(Self.mixUrl.count))] else { continue }
            graph.library.replacePlaylistTracks(playlist.id, mix.tracks)
        }
    }

    // ---------------------------------------------------------- background --

    /** Once a day in the background, within the user's limits (iOS picks the moment). */
    func schedule() {
        let s = graph.settings.settings
        let scheduler = BGTaskScheduler.shared
        let following = !graph.follows.isEmpty
        guard s.suggestions || following else {
            scheduler.cancel(taskRequestWithIdentifier: Self.backgroundTaskId)
            return
        }
        let request = BGProcessingTaskRequest(identifier: Self.backgroundTaskId)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = s.suggestionsWhileCharging
        var last = nowMs()
        if s.suggestions { last = min(last, raw?.builtAt ?? 0) }
        if following { last = min(last, graph.follows.checkedAt ?? 0) }
        let since = nowMs() - last
        let wait = max(Double(20 * Self.hour - since) / 1000, 15 * 60)
        request.earliestBeginDate = Date().addingTimeInterval(wait)
        do {
            try scheduler.submit(request)
        } catch {
            print("KultrDL: Couldn't schedule recommendations: \(error)")
        }
    }

    func run(_ task: BGProcessingTask) {
        let s = graph.settings.settings
        let follows = graph.follows
        if (!s.suggestions && follows.isEmpty) || (s.suggestionsOnWifiOnly && graph.network.expensive) || !graph.network.online {
            task.setTaskCompleted(success: true)
            schedule()
            return
        }
        let work = Task { () -> Bool in
            // The artists followed first: that is a request each, and iOS may cut the rest short.
            await follows.check()
            if Task.isCancelled { return false }
            return s.suggestions ? (try? await refresh(daily: true)) != nil : true
        }
        task.expirationHandler = {
            work.cancel()
        }
        Task {
            let ok = await work.value
            task.setTaskCompleted(success: ok)
            schedule()
        }
    }

    // --------------------------------------------------------------- cache --

    private func saveCache() { Storage.save(cache, Self.cacheFile) }

    struct CachedArtist: Codable, Sendable {
        var ref: ArtistRef?
        var at: Int64
    }

    struct Alert: Codable, Hashable {
        var key: String
        var artist: String
        var title: String
        var type: String
    }

    struct CacheData: Codable {
        var artists: [String: CachedArtist] = [:]
        var seenReleases: [String: Int64] = [:]
        var pending: [Alert] = []
        var lastSummaryAt: Int64 = 0
        /** The suggestions' releases were noted once: from then on, what is new to them is told. */
        var feedSeen = false
        var phoneScannedAt: Int64 = 0
        var phoneSongs = 0
        var navidromeSongs = 0
        /** Recent releases by the artists beyond the page's own, by artist key. */
        var recent: [String: ReleaseCheck] = [:]
        /** Artist keys Deezer doesn't know, and when it said so. */
        var unknown: [String: Int64] = [:]
        /** How many artists were still to be asked about when the last look for new releases stopped. */
        var scoutLeft = 1
        var scoutedAt: Int64 = 0

        init() {}

        /** Seen before, also when that was under another of its artists. */
        func saw(_ pick: Pick) -> Bool { pick.marks.contains { seenReleases[$0] != nil } }

        /** [picks] as seen, in every way they can turn up again: by id, and under each of their artists. */
        mutating func note(_ picks: [Pick], _ now: Int64) {
            for pick in picks { for mark in pick.marks where seenReleases[mark] == nil { seenReleases[mark] = now } }
        }

        enum CodingKeys: String, CodingKey {
            case artists, seenReleases, pending, lastSummaryAt, feedSeen, phoneScannedAt, phoneSongs, navidromeSongs
            case recent, unknown, scoutLeft, scoutedAt
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            artists = c.value(.artists, [:])
            seenReleases = c.value(.seenReleases, [:])
            pending = c.value(.pending, [])
            lastSummaryAt = c.value(.lastSummaryAt, 0)
            feedSeen = c.value(.feedSeen, !seenReleases.isEmpty)
            phoneScannedAt = c.value(.phoneScannedAt, 0)
            phoneSongs = c.value(.phoneSongs, 0)
            navidromeSongs = c.value(.navidromeSongs, 0)
            recent = c.value(.recent, [:])
            unknown = c.value(.unknown, [:])
            scoutLeft = c.value(.scoutLeft, 1)
            scoutedAt = c.value(.scoutedAt, 0)
        }
    }
}

/** Which Deezer/Apple artist a name is: found ones for four months, "not found" for three weeks. */
private final class ArtistCache: ArtistIdCache, @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: Recommender.CachedArtist]

    init(_ entries: [String: Recommender.CachedArtist]) {
        self.entries = entries
    }

    func lookup(_ key: String) -> ArtistRef?? {
        lock.lock()
        defer { lock.unlock() }
        guard let hit = entries[key] else { return nil }
        let age = nowMs() - hit.at
        let day: Int64 = 86_400_000
        let keep: Int64 = hit.ref == nil ? 21 * day : 120 * day
        return age < keep ? .some(hit.ref) : nil
    }

    func store(_ key: String, _ ref: ArtistRef?) {
        lock.lock()
        entries[key] = Recommender.CachedArtist(ref: ref, at: nowMs())
        lock.unlock()
    }

    func snapshot() -> [String: Recommender.CachedArtist] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
}

private struct LastFmSimilar: SimilarNames {
    let lastFm: LastFm
    func similar(_ artist: String) async throws -> [String] { try await lastFm.similar(artist) }
}

/** Navidrome's similar artists (from its Last.fm integration), for artists it has. */
private struct NavidromeSimilar: SimilarNames {
    let client: Subsonic
    let ids: [String: String]

    func similar(_ artist: String) async throws -> [String] {
        guard let id = ids[Credits.key(artist)] else { return [] }
        return try await client.similarArtists(id)
    }
}
