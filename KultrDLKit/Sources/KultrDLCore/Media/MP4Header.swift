import Foundation

/**
 * Mends the header of YouTube's audio files before AVFoundation reads them.
 *
 * YouTube's M4A streams are fragmented: the header ("moov") holds no
 * samples, and the audio follows in fragments. Its media header ("mdhd")
 * still gives the whole song's length, and AVFoundation adds the
 * fragments on top of that, so a 2:30 song reads as 5:00 with silence
 * after the middle. A header that holds no samples should say 0 there
 * (YouTube's older files did, and AVFoundation reads those right), so
 * that's what it is set to.
 */
public enum MP4Header {
    public struct Patch: Equatable, Sendable {
        /** Where in the file. */
        public let offset: Int
        public let bytes: [UInt8]
    }

    /**
     * The changes [head] (the start of a file) needs: none unless it's a
     * fragmented MP4 whose header holds no samples but gives its media a
     * length. The whole header must be in [head].
     */
    public static func fixes(_ head: Data) -> [Patch] {
        let b = [UInt8](head)
        guard let moov = boxes(b, 0, b.count).first(where: { $0.type == "moov" }), moov.end <= b.count else { return [] }
        let inMoov = boxes(b, moov.body, moov.end)
        guard inMoov.contains(where: { $0.type == "mvex" }) else { return [] }
        var out: [Patch] = []
        for trak in inMoov where trak.type == "trak" {
            guard let mdia = boxes(b, trak.body, trak.end).first(where: { $0.type == "mdia" }) else { continue }
            let inMdia = boxes(b, mdia.body, mdia.end)
            guard let mdhd = inMdia.first(where: { $0.type == "mdhd" }),
                  let minf = inMdia.first(where: { $0.type == "minf" }),
                  let stbl = boxes(b, minf.body, minf.end).first(where: { $0.type == "stbl" })
            else { continue }
            // Only when the header really holds no samples.
            let inStbl = boxes(b, stbl.body, stbl.end)
            guard let stsz = inStbl.first(where: { $0.type == "stsz" }), stsz.body + 12 <= stsz.end,
                  uint(b, stsz.body + 8, 4) == 0
            else { continue }
            if let stts = inStbl.first(where: { $0.type == "stts" }) {
                guard stts.body + 8 <= stts.end, uint(b, stts.body + 4, 4) == 0 else { continue }
            }
            guard mdhd.body < b.count else { continue }
            let version = b[mdhd.body]
            // version, flags, creation and modification times, timescale, then the duration.
            let at = version == 1 ? mdhd.body + 4 + 8 + 8 + 4 : mdhd.body + 4 + 4 + 4 + 4
            let size = version == 1 ? 8 : 4
            guard at + size <= mdhd.end, uint(b, at, size) != 0 else { continue }
            out.append(Patch(offset: at, bytes: [UInt8](repeating: 0, count: size)))
        }
        return out
    }

    /** [data], which starts [offset] bytes into the file, with [patches] made. */
    public static func apply(_ patches: [Patch], to data: Data, at offset: Int64) -> Data {
        let start = Int(offset)
        let end = start + data.count
        guard !data.isEmpty, patches.contains(where: { $0.offset < end && $0.offset + $0.bytes.count > start }) else { return data }
        var out = [UInt8](data)
        for patch in patches {
            for (i, byte) in patch.bytes.enumerated() {
                let at = patch.offset + i
                if at >= start && at < end { out[at - start] = byte }
            }
        }
        return Data(out)
    }

    /** Mends a file on disk the same way (a downloaded stream before it is converted). */
    public static func fix(fileAt url: URL) {
        guard let handle = try? FileHandle(forUpdating: url) else { return }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 1 << 20) else { return }
        for patch in fixes(head) {
            try? handle.seek(toOffset: UInt64(patch.offset))
            try? handle.write(contentsOf: Data(patch.bytes))
        }
    }

    // --------------------------------------------------------------------

    private struct Box {
        let type: String
        /** Where its contents start, and where it ends. */
        let body: Int
        let end: Int
    }

    private static func uint(_ b: [UInt8], _ at: Int, _ count: Int) -> UInt64 {
        guard at >= 0, at + count <= b.count else { return 0 }
        return b[at..<(at + count)].reduce(0) { $0 << 8 | UInt64($1) }
    }

    /** The boxes from [start] to [end]; the last one may run past what's here. */
    private static func boxes(_ b: [UInt8], _ start: Int, _ limit: Int) -> [Box] {
        var out: [Box] = []
        let end = min(limit, b.count)
        var at = start
        while at + 8 <= end {
            var size = Int(clamping: uint(b, at, 4))
            var header = 8
            if size == 1 {
                guard at + 16 <= end else { break }
                size = Int(clamping: uint(b, at + 8, 8))
                header = 16
            } else if size == 0 {
                size = end - at
            }
            guard size >= header, size <= Int.max - at else { break }
            let type = String(decoding: b[(at + 4)..<(at + 8)], as: UTF8.self)
            out.append(Box(type: type, body: at + header, end: at + size))
            at += size
        }
        return out
    }
}
