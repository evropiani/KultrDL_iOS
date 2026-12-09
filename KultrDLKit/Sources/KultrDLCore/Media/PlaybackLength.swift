import Foundation

/**
 * How long a song really plays when AVFoundation says otherwise.
 *
 * AVFoundation reads some of YouTube's audio files (fragmented MP4) as
 * twice as long as they are: a 2:30 song shows 5:00, and everything after
 * the middle is silence. YouTube says how long each file plays, so when
 * AVFoundation's length is clearly longer than that, YouTube's is the real
 * one, and the song ends there.
 */
public enum PlaybackLength {
    /**
     * The real length in milliseconds when [reportedMs] (AVFoundation's) is
     * wrong, or nil when it can be trusted. [streamMs] is what the site
     * said about this very file; [catalogueMs] is the song's length in the
     * catalogue it came from, which can differ a little from the recording
     * it was matched to, so it only counts when AVFoundation's is about
     * twice as long (a file saved by an older version).
     */
    public static func corrected(reportedMs: Int64, streamMs: Int64?, catalogueMs: Int64?) -> Int64? {
        guard reportedMs > 0 else { return nil }
        if let stream = streamMs, stream > 0 {
            return reportedMs > stream + max(3_000, stream / 10) ? stream : nil
        }
        if let catalogue = catalogueMs, catalogue > 30_000 {
            let ratio = Double(reportedMs) / Double(catalogue)
            return ratio > 1.9 && ratio < 2.1 ? catalogue : nil
        }
        return nil
    }
}
