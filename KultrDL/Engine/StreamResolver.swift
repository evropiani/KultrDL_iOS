import Foundation
import KultrDLCore

/**
 * Turns a track into something the player can open: its downloaded file
 * when AVPlayer can play it, otherwise the audio stream of its recording —
 * found by matching for catalogue tracks (Spotify, Apple Music…). Streams
 * are cached until shortly before their links expire. When YouTube refuses
 * a stream (403), the next client is tried; when that keeps happening, the
 * one that works is asked first from then on.
 */
@MainActor
final class StreamResolver {
    enum Resolved {
        case local(URL)
        case remote(MediaStream)
        /** Played as it is: a song in the phone's Music library, or one streamed from the user's Navidrome. */
        case direct(URL)
    }

    private unowned let graph: AppGraph
    private var cache: [String: MediaStream] = [:]
    /** When each stream in [cache] was found. */
    private var foundAt: [String: Date] = [:]
    private var refused: [String: Set<String>] = [:]
    /** Songs in a row the client asked first was refused for, while another one got them. */
    private var detours: Set<String> = []
    private var inFlight: [String: Task<Resolved, Error>] = [:]
    /** Songs being got ready ahead. */
    private var preparing: Set<String> = []

    /** What AVPlayer plays from a file (not Ogg, Opus or WebM). */
    static let playable: Set<String> = ["mp3", "m4a", "aac", "flac", "wav", "aif", "aiff", "caf", "mp4", "alac"]

    init(graph: AppGraph) {
        self.graph = graph
    }

    func local(_ trackId: String) -> URL? {
        if trackId.hasPrefix("test:") { return FileManager.default.temporaryDirectory.appendingPathComponent("tone.wav") }
        guard let url = graph.library.stored(trackId)?.localURL,
              Self.playable.contains(url.pathExtension.lowercased()),
              FileManager.default.fileExists(atPath: url.path)
        else { return nil }
        return url
    }

    func resolve(_ track: Track) async throws -> Resolved {
        if let url = local(track.id) { return .local(url) }
        if let mine = try own(track) { return mine }
        if let hit = cache[track.id], hit.expiresAt > Date().addingTimeInterval(90) { return .remote(hit) }
        if let running = inFlight[track.id] { return try await running.value }
        let task = Task { () throws -> Resolved in try await self.fetch(track) }
        inFlight[track.id] = task
        defer { inFlight[track.id] = nil }
        return try await task.value
    }

    /**
     * Gets a song that's coming up ready in the background, so it starts the
     * moment the one before it ends: its stream found and its first bytes
     * fetched (see StreamHeads). A refusal is answered with another YouTube
     * client now, not with a pause when the song is due.
     */
    func prefetch(_ track: Track) {
        guard local(track.id) == nil, track.source != .phone, track.source != .navidrome, !preparing.contains(track.id) else { return }
        if let hit = cache[track.id], hit.expiresAt > Date().addingTimeInterval(90), hit.kind == .hls || StreamHeads.shared.head(hit.url) != nil {
            return
        }
        preparing.insert(track.id)
        Task {
            defer { preparing.remove(track.id) }
            do {
                _ = try await prepare(track)
                print("KultrDL: Ready ahead: \(track.artist) – \(track.title)")
            } catch {
                print("KultrDL: Couldn't get \(track.artist) – \(track.title) ready ahead: \(describe(error))")
            }
        }
    }

    /**
     * What the player opens for [track]: resolved, and for a stream its
     * first bytes fetched (see StreamHeads). That costs no extra time, since
     * the player starts from those bytes, and a stream YouTube refuses (403)
     * is answered at once with the next client, instead of after AVPlayer
     * has given up on it.
     */
    func prepare(_ track: Track) async throws -> Resolved {
        for _ in 0...graph.engine.config.clients.count {
            let resolved = try await resolve(track)
            guard case .remote(let stream) = resolved, stream.kind == .file else { return resolved }
            let code: Int
            do {
                code = try await StreamHeads.shared.fetch(stream)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Not a refusal: the player asks again itself.
                return resolved
            }
            if (200..<300).contains(code) { return resolved }
            if [401, 403, 410].contains(code), refuse(track.id) {
                print("KultrDL: YouTube refused the stream of \(track.title) (HTTP \(code)); trying another client")
                continue
            }
            throw KultrError("its stream answered HTTP \(code)")
        }
        throw KultrError("YouTube refused every way of playing “\(track.title)” on this network. Try Settings → Engine → Test YouTube.")
    }

    func invalidate(_ trackId: String) {
        cache[trackId] = nil
    }

    /**
     * The user's own songs play from where they are: a file in the phone's
     * Music library, or a stream from their Navidrome with the login added.
     * Music-library songs without a file (streamed from Apple Music, or in
     * iCloud) are matched like catalogue songs instead.
     */
    private func own(_ track: Track) throws -> Resolved? {
        switch track.source {
        case .phone:
            guard let url = track.streamUrl.flatMap(URL.init(string:)) else { return nil }
            return .direct(url)
        case .navidrome:
            let (client, songId) = try navidrome(track)
            guard let url = URL(string: try client.authenticate(client.streamUrl(songId))) else { throw KultrError("The Navidrome address is broken.") }
            return .direct(url)
        default:
            return nil
        }
    }

    /**
     * The Navidrome signed in to now and the song's id there. The address
     * saved with the song isn't used: it may be of an earlier server, or
     * come out of someone's backup, and must not get the login.
     */
    private func navidrome(_ track: Track) throws -> (Subsonic, String) {
        guard let client = graph.navidrome.client(graph.http) else {
            throw KultrError("Navidrome isn't connected any more (Settings → Recommendations → Navidrome).")
        }
        guard let songId = Subsonic.songId(track) else { throw KultrError("Unknown Navidrome song.") }
        return (client, songId)
    }

    private var preferredClient: String? {
        let key = graph.settings.settings.youtubeClient
        return key.isEmpty ? nil : key
    }

    private func fetch(_ track: Track) async throws -> Resolved {
        let source = try await sourceUrl(track)
        let saver = graph.settings.settings.streamQuality == .saver
        let skip = refused[track.id] ?? []
        var only: String?
        if !skip.isEmpty, StreamFinder.isYouTube(source) {
            guard let next = graph.engine.config.order(startingWith: preferredClient).first(where: { !skip.contains($0.key) }) else {
                throw KultrError("YouTube refused every way of playing “\(track.title)” on this network. Try Settings → Engine → Test YouTube.")
            }
            only = next.key
        }
        let stream = try await graph.finder.find(source, purpose: .playback(saver: saver), client: preferredClient, onlyClient: only)
        cache[track.id] = stream
        foundAt[track.id] = Date()
        return .remote(stream)
    }

    /**
     * YouTube refused [trackId]'s stream: the next attempt asks another
     * client. False when it wasn't a YouTube stream or every client failed.
     */
    func refuse(_ trackId: String) -> Bool {
        guard let client = cache[trackId]?.client else { return false }
        if let found = foundAt[trackId], Date().timeIntervalSince(found) > 120 {
            // A link that was good a while ago is only too old, or was made for
            // another network: the same client gives a fresh one.
            cache[trackId] = nil
            return true
        }
        var set = refused[trackId] ?? []
        set.insert(client)
        refused[trackId] = set
        cache[trackId] = nil
        return graph.engine.config.clients.contains { !set.contains($0.key) }
    }

    /** [trackId] plays. */
    func playing(_ trackId: String) {
        worked(cache[trackId]?.client, for: trackId, after: refused[trackId] ?? [])
        refused[trackId] = nil
    }

    /**
     * [client] got a song, after [refused] ones didn't. Once can be a hiccup
     * on YouTube's side; when the client asked first is refused for three
     * songs in a row, the one that works is asked first from then on.
     */
    func worked(_ client: String?, for trackId: String, after refused: Set<String>) {
        guard let client else { return }
        if refused.isEmpty {
            if client == graph.engine.config.order(startingWith: preferredClient).first?.key { detours = [] }
            return
        }
        detours.insert(trackId)
        guard detours.count >= 3 else { return }
        detours = []
        if client != graph.settings.settings.youtubeClient {
            graph.settings.update { $0.youtubeClient = client }
        }
    }

    /**
     * The page to read for [track]: its own stream, or for a catalogue track
     * the recording it was matched to (found once, then remembered).
     */
    func sourceUrl(_ track: Track) async throws -> String {
        switch track.source {
        case .navidrome:
            // The original file, with the login.
            let (client, songId) = try navidrome(track)
            return try client.authenticate(client.downloadUrl(songId))
        case .phone where track.streamUrl != nil:
            throw KultrError("“\(track.title)” is already on this phone.")
        case .phone:
            break
        default:
            if let url = track.streamUrl { return url }
        }
        if let url = graph.library.stored(track.id)?.matchedUrl { return url }
        if let url = track.matchUrl {
            graph.library.remember([track])
            graph.library.setMatchedUrl(track.id, url)
            return url
        }
        guard let url = try await graph.catalog.match(track)?.streamUrl else {
            throw KultrError("Couldn't find “\(track.title)” by \(track.artist) on YouTube Music.")
        }
        graph.library.remember([track])
        graph.library.setMatchedUrl(track.id, url)
        return url
    }

    /** Forget the recording a catalogue track was matched to, to search again. */
    func rematch(_ trackId: String) {
        graph.library.setMatchedUrl(trackId, nil)
        cache[trackId] = nil
        refused[trackId] = nil
    }
}
