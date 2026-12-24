#if DEBUG
import Foundation
import KultrDLCore

/**
 * For CI's simulator screenshots only (Debug builds). With KULTRDL_SCREEN
 * set, KultrDL fills its library from real searches, opens that screen and
 * drops a marker file in Documents so the script knows when to take the
 * picture. The "downloads" screen runs a real download and conversion on
 * the way, and notes how it went in the marker.
 */
@MainActor
enum ScreenshotDriver {
    /** What the screens search for: freely licensed artists in the store run (KULTRDL_*). */
    private static func query(_ key: String, _ fallback: String) -> String {
        ProcessInfo.processInfo.environment[key].flatMap { $0.isEmpty ? nil : $0 } ?? fallback
    }

    static func start() {
        let env = ProcessInfo.processInfo.environment
        guard let screen = env["KULTRDL_SCREEN"], !screen.isEmpty else { return }
        Task { @MainActor in
            let graph = AppGraph.shared
            let look: ThemeMode = env["KULTRDL_LOOK"] == "light" ? .light : .dark
            if graph.settings.settings.theme != look { graph.settings.update { $0.theme = look } }
            try? await Task.sleep(nanoseconds: 800_000_000)
            let note = await open(screen, graph)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            mark(screen, note)
        }
    }

    private static func seed(_ graph: AppGraph) async -> [Track] {
        if graph.library.favorites.count >= 4 { return graph.library.favorites }
        guard let found = try? await graph.catalog.search(.youtubeMusic, query("KULTRDL_SEED", "Daft Punk")) else { return [] }
        let tracks = Array(found.tracks.prefix(8))
        graph.library.setFavorite(Array(tracks.prefix(5)), true)
        for track in tracks.suffix(4) { graph.library.markPlayed(track.id) }
        if graph.library.playlists.isEmpty, tracks.count > 3 {
            graph.library.createPlaylist("Late night", Array(tracks.prefix(4)))
        }
        return tracks
    }

    /** Favourites from a few artists, then a real "For you" from Deezer, Apple Music and YouTube Music. */
    private static func suggestions(_ graph: AppGraph) async -> String {
        _ = await seed(graph)
        if graph.library.favorites.count < 9 {
            for liked in query("KULTRDL_LIKES", "Massive Attack Teardrop|Air Sexy Boy|Justice D.A.N.C.E.").split(separator: "|").map(String.init) {
                guard let found = try? await graph.catalog.search(.youtubeMusic, liked) else { continue }
                let tracks = Array(found.tracks.prefix(3))
                graph.library.setFavorite(tracks, true)
                for track in tracks { graph.library.markPlayed(track.id) }
            }
        }
        do {
            let feed = try await graph.recommender.refresh()
            return "feed: \(feed.releases.count) releases, \(feed.mixes.count) mixes (\(feed.mixes.map { "\($0.title) \($0.tracks.count)" }.joined(separator: ", "))), "
                + "\(feed.albums.count) albums, \(feed.missing.count) missing, \(feed.rediscover.count) rediscover, offline \(feed.offline), seeds \(feed.seeds.prefix(6).joined(separator: ", "))"
        } catch {
            return "feed failed: \(describe(error))"
        }
    }

    private static func follow(_ graph: AppGraph) async {
        guard graph.follows.isEmpty else { return }
        for name in query("KULTRDL_FOLLOW", "Taylor Swift|Drake|Bad Bunny|David Guetta|Armin van Buuren").split(separator: "|").map(String.init) {
            if let artist = try? await graph.follows.find(name) { graph.follows.follow(artist) }
        }
    }

    private static func following(_ graph: AppGraph) async -> String {
        // Three months, so that there is something to show whenever this runs.
        graph.settings.update { $0.releaseWindowDays = 90 }
        await follow(graph)
        await graph.follows.check(force: true)
        let follows = graph.follows
        var note = "\(follows.artists.count) followed, \(follows.releases.count) new releases"
        guard let first = follows.releases.first else { return note }
        note += ": " + follows.releases.prefix(6).map { "\($0.artist) – \($0.collection.title) (\($0.collection.releaseDate ?? "?"))" }.joined(separator: ", ")

        // The same release forgotten and asked about again: that is news.
        graph.recommender.forgetSeen(first.key)
        follows.forgetChecks()
        await follows.check()
        note += "; told: \(graph.recommender.lastTold.isEmpty ? "nothing" : graph.recommender.lastTold)"

        // The button on a short release: its songs found and downloaded.
        let single = follows.releases.first { $0.reason != "Album" } ?? first
        follows.download([single.page])
        for _ in 0..<150 {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            let state = follows.state(single.page)
            if state == .done || state == .none { break }
        }
        return note + "; download of \(single.collection.title): \(follows.state(single.page))"
    }

    /** What a backup gives away about servers, and that a password left in the Keychain reaches none restored from one. */
    private static func backup(_ graph: AppGraph) -> String {
        var server = SavedServer(name: "Test", serverProtocol: .sftp, host: "nas.example", port: 22)
        server.username = "somebody"
        server.folders = ["/music"]
        graph.servers.save(server)
        server.setSecrets(password: "not-a-password", privateKey: "", passphrase: "")
        let before = graph.settings.settings.destination
        graph.settings.update { $0.destination = Destination(serverId: server.id, folder: "/music") }
        func written(_ withServers: Bool) -> Data { (try? BackupFile.of(graph, withServers: withServers).encode()) ?? Data() }
        func says(_ data: Data) -> String {
            let text = String(decoding: data, as: UTF8.self)
            let found = [server.host, server.id, server.username, "not-a-password"].filter { text.contains($0) }
            return "\(data.count) bytes with [\(found.joined(separator: ", "))]"
        }
        let plain = written(false), full = written(true)
        graph.settings.update { $0.destination = before }
        graph.servers.remove(server.id)
        Keychain.set("not-a-password", for: "\(server.id).password")
        let restored = (try? BackupFile.decode(full)).map { graph.servers.restore($0.servers) } ?? -1
        let back = graph.servers.get(server.id)
        defer { graph.servers.remove(server.id) }
        return "without servers: \(says(plain)); with: \(says(full)); restored \(restored): \(back?.address ?? "nothing"), password \(back?.password.isEmpty == false ? "LEFT" : "gone")"
    }

    private static func open(_ screen: String, _ graph: AppGraph) async -> String {
        let actions = graph.actions
        switch screen {
        case "home":
            let tracks = await seed(graph)
            actions.selectTab(.home)
            return "ok \(tracks.count) seeded"
        case "search":
            graph.ui.searchQuery = ""
            actions.selectTab(.search)
        case "found":
            actions.search(query("KULTRDL_FOUND", "Get Lucky"))
            try? await Task.sleep(nanoseconds: 4_000_000_000)
        case "album":
            guard let found = try? await graph.catalog.search(.youtubeMusic, query("KULTRDL_ALBUM", "Random Access Memories")), let album = found.collections.first else {
                return "no album found"
            }
            actions.selectTab(.home)
            actions.openCollection(album)
            try? await Task.sleep(nanoseconds: 4_000_000_000)
        case "player", "mini":
            // As people first see it (the Karousel screen leaves it on).
            if graph.player.shuffleMode != .off { graph.player.cycleShuffle() }
            if graph.player.shuffleMode != .off { graph.player.cycleShuffle() }
            let tracks = await seed(graph)
            guard !tracks.isEmpty else { return "nothing to play" }
            actions.selectTab(.home)
            actions.play(tracks, 0)
            for _ in 0..<40 {
                if graph.player.state.isPlaying { break }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            let state = graph.player.state
            if screen == "player" { actions.openPlayer() }
            return state.isPlaying ? "ok playing \(graph.player.positionMs()) ms" : "not playing (buffering \(state.buffering))"
        case "return":
            let rate = 8000, n = rate * 1200
            var d = Data()
            func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
            func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
            d.append(contentsOf: Array("RIFF".utf8)); u32(36 + n * 2); d.append(contentsOf: Array("WAVEfmt ".utf8))
            u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16); d.append(contentsOf: Array("data".utf8)); u32(n * 2)
            var samples = [Int16](repeating: 0, count: n)
            for i in 0..<n { samples[i] = Int16(4000 * sin(Double(i) * 2 * .pi * 330 / Double(rate))) }
            samples.withUnsafeBytes { d.append(contentsOf: $0) }
            try? d.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("tone.wav"))
            actions.selectTab(.home)
            actions.play([Track(id: "test:1", source: .web, title: "Test Song", artist: "Test Artist"), Track(id: "test:2", source: .web, title: "Second Song", artist: "Test Artist")], 0)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            return "playing \(graph.player.state.isPlaying)"
        case "karousel":
            // A single song with Karousel on: it adds music like it, under its own heading in Up next.
            let tracks = await seed(graph)
            guard let first = tracks.first else { return "nothing to play" }
            actions.selectTab(.home)
            actions.play([first], 0)
            for _ in 0..<3 where graph.player.shuffleMode != .karousel { graph.player.cycleShuffle() }
            for _ in 0..<90 {
                if !graph.player.state.karousel.isEmpty { break }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            actions.openPlayer()
            let state = graph.player.state
            let next = state.upNext.prefix(6).map { "\($0.track.artist) – \($0.track.title)\($0.karousel ? " [K]" : "")" }
            return "mode \(graph.player.shuffleMode), \(state.karousel.count) added by Karousel; up next: \(next.joined(separator: ", "))"
        case "library":
            _ = await seed(graph)
            actions.selectTab(.library)
        case "downloads":
            let tracks = await seed(graph)
            actions.selectTab(.downloads)
            guard let track = tracks.first else { return "nothing to download" }
            if !graph.library.isDownloaded(track.id) {
                graph.downloads.enqueue([track], preset: DownloadPreset(format: .mp3, quality: .k320), destination: nil)
                for _ in 0..<150 {
                    let state = graph.downloads.job(track.id)?.state
                    if state == .done || state == .failed { break }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
            let job = graph.downloads.job(track.id)
            let stored = graph.library.stored(track.id)
            return "download \(job?.state.rawValue ?? "none"): \(job?.message ?? "") file=\(stored?.localPath ?? "-") size=\(stored?.localSize ?? 0)"
        case "queued":
            // Songs that are nothing but queued: the script closes the app on them, "resumed" says what became of them.
            guard let found = try? await graph.catalog.search(.soundcloud, "Kevin MacLeod"), !found.tracks.isEmpty else { return "nothing found" }
            graph.downloads.clearFinished()
            graph.downloads.enqueue(Array(found.tracks.prefix(4)), preset: DownloadPreset(format: .mp3, quality: .k320), destination: nil)
            actions.selectTab(.downloads)
            return "\(graph.downloads.activeCount) in the queue"
        case "resumed":
            actions.selectTab(.downloads)
            let waiting = graph.downloads.activeCount
            for _ in 0..<150 where graph.downloads.activeCount > 0 { try? await Task.sleep(nanoseconds: 1_000_000_000) }
            let jobs = graph.downloads.jobs.map { job -> String in
                let song = graph.library.track(job.trackId)?.title ?? "UNKNOWN SONG"
                return "\(song) \(job.state.rawValue) \(job.message ?? "") \(graph.library.stored(job.trackId)?.localSize ?? 0)"
            }
            return "\(waiting) still in the queue; \(jobs.joined(separator: "; "))"
        case "backup":
            actions.selectTab(.settings)
            return backup(graph)
        case "foryou":
            actions.selectTab(.home)
            return await suggestions(graph)
        case "mix":
            let note = await suggestions(graph)
            actions.selectTab(.home)
            if let mix = graph.recommender.feed?.mixes.first(where: { $0.id.hasPrefix("daily-") }) ?? graph.recommender.feed?.mixes.first {
                actions.openCollection(mix.asCollection())
            }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            return note
        case "following":
            // Artists followed for real, their newest release downloaded with its button, and an alert for a release made new again.
            let note = await following(graph)
            actions.openLibrary(.following)
            return note
        case "artist":
            await follow(graph)
            guard let artist = graph.follows.artists.first else { return "no one to open" }
            actions.selectTab(.home)
            actions.openArtist(artist.ref)
            let found = (try? await graph.follows.discography(artist.ref)) ?? []
            let newest = found.prefix(3).map { "\($0.releaseDate ?? "?") \($0.title)" }.joined(separator: ", ")
            return "\(artist.name): \(found.count) releases; newest \(newest)"
        case "recommendations":
            actions.selectTab(.settings)
            graph.ui.setPath([.recommendations], for: .settings)
        case "navidrome", "navidrome-listener":
            // The throwaway Navidrome the probe started on the runner: signed in as its admin, the page
            // suggests the account you listen with; switching to that keeps the admin for rescans.
            let address = ProcessInfo.processInfo.environment["KULTRDL_NAVIDROME"] ?? "http://127.0.0.1:4533"
            let store = graph.navidrome
            func read() async -> String {
                do { return try await graph.recommender.syncNavidrome() } catch { return "sync failed: \(describe(error))" }
            }
            await store.signIn(graph.http, url: address, username: "admin", password: "kultr-pass")
            var note = await read()
            if screen == "navidrome-listener" {
                let kept = await store.signIn(graph.http, url: address, username: "listener", password: "listen-pass")
                note += "; kept \(kept ?? "none"); " + (await read())
            }
            note += "; isAdmin \(store.config.isAdmin.map { "\($0)" } ?? "nil"), hasAdmin \(store.hasAdmin), rescans as \(store.scanClient(graph.http)?.server.username ?? "-"), keychain \(store.password.isEmpty ? "empty" : "ok")"
            actions.selectTab(.settings)
            graph.ui.setPath([.recommendations, .navidrome], for: .settings)
            return note
        case "settings":
            actions.selectTab(.settings)
        case "whatsnew":
            actions.selectTab(.home)
            graph.ui.whatsNew = true
        case "servers":
            actions.selectTab(.settings)
            graph.ui.setPath([.servers], for: .settings)
        case "appearance":
            actions.selectTab(.settings)
            graph.ui.setPath([.appearance], for: .settings)
        default:
            actions.selectTab(.home)
        }
        return "ok"
    }

    private static func mark(_ screen: String, _ note: String) {
        let url = Storage.documents.appendingPathComponent(".kultrdl-ready-\(screen)")
        try? note.write(to: url, atomically: true, encoding: .utf8)
    }
}
#endif
