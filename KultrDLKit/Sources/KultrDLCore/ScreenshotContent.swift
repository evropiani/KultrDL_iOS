import Foundation

/**
 * For CI's simulator screenshots only (Debug builds). With KULTRDL_ONLY set
 * in the environment (artist names, separated by "|"), search results,
 * suggestions and the charts keep only those artists, so the pictures show nothing but
 * freely licensed music (see docs/screenshots/CREDITS.md). Without it,
 * always outside CI, nothing changes.
 */
public enum ScreenshotContent {
    public static let artists: [String]? = {
        #if DEBUG
        guard let raw = ProcessInfo.processInfo.environment["KULTRDL_ONLY"], !raw.isEmpty else { return nil }
        let names = raw.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        return names.isEmpty ? nil : names
        #else
        return nil
        #endif
    }()

    public static func allows(artist: String?) -> Bool {
        guard let artists else { return true }
        guard let artist = artist?.lowercased() else { return false }
        return artists.contains { artist.contains($0) }
    }

    public static func allows(_ track: Track) -> Bool { allows(artist: track.artist) }

    public static func allows(_ collection: TrackCollection) -> Bool { allows(artist: collection.subtitle) }

    public static func filter(_ list: [ArtistRef]) -> [ArtistRef] { list.filter { allows(artist: $0.name) } }

    public static func filter(_ results: SearchResults) -> SearchResults {
        guard artists != nil else { return results }
        return SearchResults(tracks: results.tracks.filter(allows), collections: results.collections.filter(allows))
    }

    public static func filter(_ feed: Feed) -> Feed {
        guard artists != nil else { return feed }
        var feed = feed
        feed.releases = feed.releases.filter { allows(artist: $0.artist) }
        feed.similarReleases = feed.similarReleases.filter { allows(artist: $0.artist) }
        feed.albums = feed.albums.filter { allows(artist: $0.artist) }
        feed.missing = feed.missing.filter { allows(artist: $0.artist) }
        feed.rediscover = feed.rediscover.filter(allows)
        feed.mixes = feed.mixes.compactMap { mix in
            var mix = mix
            mix.tracks = mix.tracks.filter(allows)
            return mix.tracks.isEmpty ? nil : mix
        }
        return feed
    }
}
