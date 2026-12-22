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
