import Foundation
import KultrDLCore
import Observation

/** How far the one-tap download of a release is. */
enum ReleaseDownload: Equatable {
    case none
    /** Its songs are being looked up. */
    case looking
    /** Waiting or downloading, 0 to 1. */
    case going(Double)
    case done
}

/** The songs a release was downloaded as, to show how far along it is. */
private struct FetchedRelease: Codable, Hashable {
    var songs: [String]
    /** Songs that went to a server, which leaves no file on the phone to go by. */
    var sent: [String] = []
    var at: Int64 = nowMs()

    init(songs: [String]) {
        self.songs = songs
    }

    enum CodingKeys: String, CodingKey { case songs, sent, at }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        songs = c.value(.songs, [])
        sent = c.value(.sent, [])
        at = c.value(.at, 0)
    }
}

private struct FollowsData: Codable {
    var artists: [FollowedArtist] = []
    var checked: [String: ReleaseCheck] = [:]
    var fetched: [String: FetchedRelease] = [:]

    init() {}

    enum CodingKeys: String, CodingKey { case artists, checked, fetched }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        artists = c.value(.artists, [])
        checked = c.value(.checked, [:])
        fetched = c.value(.fetched, [:])
    }
}

/**
 * The artists the user follows and what they released lately. Asked for a
 * few times a day while the app is used and once a day in the background,
 * whether suggestions are on or not. Releases download with one tap.
 */
@MainActor
@Observable
final class Follows {
    private static let file = "following.json"
    private static let checkEvery: Int64 = 6 * 3_600_000
    private static let maxFetched = 500

    private var data: FollowsData
    /** Asking the catalogue about the artists now. */
    private(set) var checking = false
    /** Nobody could be asked about last time (offline, mostly). */
    private(set) var failed = false
    /** Releases whose songs are being looked up for a download, by collection id. */
    private var looking: Set<String> = []

    @ObservationIgnored private unowned let graph: AppGraph
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var releasesKey: ReleasesKey?
    @ObservationIgnored private var releasesFound: [Pick] = []
    /** Discographies opened since the app started, by artist id. */
    @ObservationIgnored private var pages: [String: [TrackCollection]] = [:]
    @ObservationIgnored private let directory: CatalogDirectory

    init(graph: AppGraph) {
        self.graph = graph
        let shared = graph.settings.shared
        directory = CatalogDirectory(deezer: graph.catalog.deezer, apple: graph.catalog.apple, useDeezer: { shared.value.useDeezer })
        data = Storage.load(FollowsData.self, Self.file) ?? FollowsData()
    }

    private func save() { Storage.save(data, Self.file) }

    // ------------------------------------------------------------- artists --

    /** The artists followed, by name. */
    var artists: [FollowedArtist] {
        data.artists.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var isEmpty: Bool { data.artists.isEmpty }

    /** For backups: in the order they were followed. */
    var forBackup: [FollowedArtist] { data.artists }

    func isFollowing(_ artist: ArtistRef) -> Bool { data.artists.contains { $0.isSame(artist) } }

    /** For a name from a song or an album, which doesn't say which catalogue artist it is. */
    func isFollowing(name: String) -> Bool {
        let key = Credits.key(name)
        return !key.isEmpty && data.artists.contains { Credits.key($0.name) == key }
    }

    func follow(_ artist: ArtistRef) {
        guard !isFollowing(artist) else { return }
        // Following someone is the opposite of never wanting to hear them.
        if graph.taste.isBlocked(artist.name) { graph.taste.unblock(artist.name) }
        data.artists.append(FollowedArtist(artist, at: nowMs()))
        save()
        graph.recommender.askAboutAlerts()
        graph.recommender.schedule()
        Task { await check() }
    }

    func unfollow(_ artist: ArtistRef) { remove { $0.isSame(artist) } }

    func unfollow(names: [String]) {
        let keys = Set(names.map(Credits.key))
        remove { keys.contains(Credits.key($0.name)) }
    }

    private func remove(_ which: (FollowedArtist) -> Bool) {
        let gone = data.artists.filter(which).map(\.id)
        guard !gone.isEmpty else { return }
        data.artists.removeAll { gone.contains($0.id) }
        for id in gone { data.checked[id] = nil }
        save()
        graph.recommender.schedule()
    }

    /** From a backup: added to the artists followed here. */
    func restore(_ from: [FollowedArtist]) {
        let new = from.filter { !$0.id.isEmpty && !isFollowing($0.ref) && !graph.taste.isBlocked($0.name) }.distinct { $0.id }
        guard !new.isEmpty else { return }
        data.artists += new
        save()
        graph.recommender.schedule()
        Task { await check() }
    }

    /** Which artist a name is, or nil when neither Deezer nor Apple Music knows them. */
    func find(_ name: String) async throws -> ArtistRef? {
        if let known = data.artists.first(where: { Credits.key($0.name) == Credits.key(name) }) { return known.ref }
        return try await directory.find(name)
    }

    func search(_ query: String) async throws -> [ArtistRef] {
        ScreenshotContent.filter(Following.matching(try await directory.searchArtists(query), query))
    }

    /** Everything an artist released, newest first. */
    func discography(_ artist: ArtistRef) async throws -> [TrackCollection] {
        if let page = pages[artist.id] { return page }
        let all = try await directory.discography(artist)
        pages[artist.id] = all
        return all
    }

    // ------------------------------------------------------------ releases --

    private struct ReleasesKey: Equatable {
        var artists: [FollowedArtist]
        var checkedAt: [String: Int64]
        var days: Int
        var taste: TasteData
        var today: Day
    }

    /** What the artists followed released lately ("Counts as new for" in Settings), newest first. */
    var releases: [Pick] {
        let days = graph.settings.settings.releaseWindowDays
        let key = ReleasesKey(artists: data.artists, checkedAt: data.checked.mapValues(\.at), days: days, taste: graph.taste.data, today: .today())
        if key == releasesKey { return releasesFound }
        let rules = Rules(blocks: graph.taste.blocks, dismissed: graph.taste.dismissedKeys)
        releasesFound = Following.newReleases(data.artists, checked: data.checked, windowDays: days, rules: rules)
        releasesKey = key
        return releasesFound
    }

    /** When the artist asked about longest ago was asked about; nil when someone hasn't been yet. */
    var checkedAt: Int64? {
        var oldest: Int64?
        for artist in data.artists {
            guard let at = data.checked[artist.id]?.at else { return nil }
            oldest = min(oldest ?? at, at)
        }
        return oldest
    }

    func checkIfStale() {
        guard !isEmpty else { return }
        Task { await check() }
    }

    /** Asks about every artist not asked about in the last hours, or ([force]) about all of them. */
    func check(force: Bool = false) async {
        while let running {
            await running.value
            if self.running == running { self.running = nil }
        }
        let now = nowMs()
        // Longest ago first, so that everyone gets their turn when a check is cut short.
        let due = data.artists
            .filter { force || now - (data.checked[$0.id]?.at ?? 0) >= Self.checkEvery }
            .sorted { (data.checked[$0.id]?.at ?? 0) < (data.checked[$1.id]?.at ?? 0) }
        guard !due.isEmpty else { return }
        let task = Task { await self.ask(due, now) }
        running = task
        // Cancelling the caller (the background task running out of time) stops the check too.
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if running == task { running = nil }
    }

    private func ask(_ due: [FollowedArtist], _ now: Int64) async {
        checking = true
        defer { checking = false }
        let directory = self.directory
        let answers = await Following.check(due, now: now, log: { print("KultrDL: Following: \($0)") }) { try await directory.discography($0) }
        if !Task.isCancelled { failed = answers.isEmpty }
        // Someone unfollowed in the meantime stays unfollowed.
        let followed = data.artists.filter { answers[$0.id] != nil }
        // What someone has out when they are first asked about is no news.
        let names = Set(followed.filter { data.checked[$0.id] != nil }.map(\.name))
        for artist in followed { data.checked[artist.id] = answers[artist.id] }
        save()
        graph.recommender.announce(
            releases.filter { pick in pick.artists.contains { names.contains($0) } },
            known: Following.newReleases(followed, checked: data.checked, windowDays: Following.keepDays)
        )
        print("KultrDL: Following: asked about \(answers.count) of \(due.count) artists; \(releases.count) new releases")
    }

    #if DEBUG
    /** CI's screenshots: forgets when everyone was asked about. */
    func forgetChecks() {
        for id in data.checked.keys { data.checked[id]?.at = 0 }
    }
    #endif

    // ------------------------------------------------------------ download --

    func state(_ release: TrackCollection) -> ReleaseDownload {
        if looking.contains(release.id) { return .looking }
        guard let fetched = data.fetched[release.id], !fetched.songs.isEmpty else { return .none }
        var there = 0.0
        var active = false
        for id in fetched.songs {
            let job = graph.downloads.job(id)
            if job?.state == .queued || job?.state == .running {
                active = true
                if let live = graph.downloads.live, live.trackId == id { there += live.fraction }
            } else if graph.library.isDownloaded(id) || fetched.sent.contains(id) {
                there += 1
            }
        }
        let total = Double(fetched.songs.count)
        if active { return .going(min(1, there / total)) }
        return there >= total ? .done : .none
    }

    /** One tap: finds the release's songs and downloads them the way Settings → Downloads says. */
    func download(_ releases: [TrackCollection]) {
        let wanted = releases.filter { state($0) == .none }
        guard !wanted.isEmpty else { return }
        looking.formUnion(wanted.map(\.id))
        Task {
            var songs: [Track] = []
            var problem: String?
            for release in wanted {
                do {
                    let full = try await graph.catalog.load(release)
                    let tracks = graph.taste.blocks.tracks(full.tracks)
                    if tracks.isEmpty { throw KultrError("no songs yet") }
                    remember(release.id, tracks)
                    songs += tracks
                } catch {
                    problem = "Couldn't open “\(release.title)”: \(describe(error))"
                }
                looking.remove(release.id)
            }
            if !songs.isEmpty { graph.actions.download(songs) }
            if let problem { graph.messages.error(problem) }
        }
    }

    private func remember(_ id: String, _ tracks: [Track]) {
        data.fetched[id] = FetchedRelease(songs: tracks.map(\.id).distinct { $0 })
        if data.fetched.count > Self.maxFetched, let oldest = data.fetched.min(by: { $0.value.at < $1.value.at })?.key {
            data.fetched[oldest] = nil
        }
        save()
    }

    /** From the downloads queue: a song arrived on a server. */
    func noteSent(_ trackId: String) {
        let releases = data.fetched.filter { $0.value.songs.contains(trackId) && !$0.value.sent.contains(trackId) }.map(\.key)
        guard !releases.isEmpty else { return }
        for id in releases { data.fetched[id]?.sent.append(trackId) }
        save()
    }
}
