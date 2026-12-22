import Foundation

/**
 * The links in a backup file. A backup may come from anyone, and is passed
 * around: on the way out it doesn't say where the user's Navidrome is, and
 * on the way in only ordinary web links are taken.
 */
public enum BackupLinks {
    /** Songs in the phone's own Music library. */
    private static let phoneScheme = "ipod-library://"

    /** [track] as it is written into a backup: a song on Navidrome without the server's address. */
    public static func outgoing(_ track: Track) -> Track {
        guard track.source == .navidrome else { return track }
        var out = track
        out.artworkUrl = outgoingCover(track.artworkUrl)
        out.pageUrl = nil
        out.streamUrl = Subsonic.withoutServer(track.streamUrl)
        out.matchUrl = nil
        return out
    }

    public static func outgoingCover(_ url: String?) -> String? {
        Subsonic.isCover(url) ? Subsonic.withoutServer(url) : url
    }

    /** [track] from a backup, with every link that isn't one left out. */
    public static func incoming(_ track: Track) -> Track {
        var clean = track
        clean.artworkUrl = cover(track.artworkUrl)
        clean.pageUrl = web(track.pageUrl)
        clean.streamUrl = web(track.streamUrl)
        clean.matchUrl = web(track.matchUrl)
        switch track.source {
        case .navidrome: return outgoing(clean)
        case .phone: clean.streamUrl = phone(track.streamUrl)
        default: break
        }
        return clean
    }

    public static func web(_ url: String?) -> String? { url.flatMap { Links.isWeb($0) ? $0 : nil } }

    public static func cover(_ url: String?) -> String? { web(url).flatMap { outgoingCover($0) } }

    private static func phone(_ url: String?) -> String? {
        url.flatMap { $0.hasPrefix(phoneScheme) && !$0.contains("..") ? $0 : nil }
    }
}
