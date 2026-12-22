import Foundation

/**
 * Reads the audio track of a WebM (Matroska) file: its codec, codec
 * private data and packets with their times. YouTube's Opus streams come
 * this way; KultrDL decodes them with libopus, or moves the packets into
 * an Ogg file untouched.
 */
public struct WebMAudio: Sendable {
    public struct Packet: Sendable {
        /** A piece of the file, which stays on disk until it's read: its first index isn't 0. */
        public let data: Data
        /** From the start of the file, in nanoseconds. */
        public let timeNs: Int64
    }

    public var codecId: String = ""
    public var codecPrivate = Data()
    public var sampleRate: Double = 48000
    public var channels: Int = 2
    /** Nanoseconds of priming (Opus pre-skip) to drop. */
    public var codecDelayNs: Int64 = 0
    /** Nanoseconds of padding at the end to drop. */
    public var discardPaddingNs: Int64 = 0
    public var durationNs: Int64?
    public var packets: [Packet] = []

    public var isOpus: Bool { codecId == "A_OPUS" }

    public static func read(_ url: URL) throws -> WebMAudio {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        var reader = EBMLReader(data, from: data.startIndex, to: data.endIndex)
        return try reader.readAudio()
    }
}

/**
 * Reads the elements of [bytes] between [from] and [to]. The file may be
 * damaged: nothing it says about a size or a time is taken for granted.
 */
struct EBMLReader {
    let bytes: Data
    let end: Int
    var pos: Int

    init(_ bytes: Data, from: Int, to: Int) {
        self.bytes = bytes
        pos = from
        end = to
    }

    struct Element {
        let id: UInt32
        let start: Int
        /** nil: unknown size (to the end of the parent). */
        let size: Int?
    }

    private mutating func vint(keepMarker: Bool) -> (UInt64, Int)? {
        guard pos < end else { return nil }
        let first = bytes[pos]
        var length = 1
        var mask: UInt8 = 0x80
        while length <= 8 && (first & mask) == 0 {
            length += 1
            mask >>= 1
        }
        guard length <= 8, pos + length <= end else { return nil }
        var value = UInt64(keepMarker ? first : first & (mask &- 1))
        for i in 1..<length { value = (value << 8) | UInt64(bytes[pos + i]) }
        pos += length
        return (value, length)
    }

    private mutating func element() -> Element? {
        guard let (id, _) = vint(keepMarker: true), let (size, length) = vint(keepMarker: false) else { return nil }
        let unknown = size == (UInt64(1) << (7 * UInt64(length))) - 1
        // Never past the end, whatever it says.
        return Element(id: UInt32(truncatingIfNeeded: id), start: pos, size: unknown ? nil : Int(min(size, UInt64(end - pos))))
    }

    private func uint(_ e: Element) -> UInt64 {
        var v: UInt64 = 0
        for i in 0..<min(8, e.size ?? 0) { v = (v << 8) | UInt64(bytes[e.start + i]) }
        return v
    }

    /** A length of time in nanoseconds, or 0 when it's longer than any priming or padding. */
    private func shortTime(_ ns: Int64) -> Int64 { (0...10_000_000_000).contains(ns) ? ns : 0 }

    private func sint(_ e: Element) -> Int64 {
        let n = e.size ?? 0
        guard (1...8).contains(n) else { return 0 }
        let u = uint(e)
        let shift = UInt64(64 - 8 * n)
        return Int64(bitPattern: u << shift) >> Int64(shift)
    }

    private func float(_ e: Element) -> Double {
        let u = uint(e)
        if e.size == 4 { return Double(Float(bitPattern: UInt32(truncatingIfNeeded: u))) }
        return Double(bitPattern: u)
    }

    private func string(_ e: Element) -> String {
        String(decoding: bytes[e.start..<(e.start + (e.size ?? 0))].prefix { $0 != 0 }, as: UTF8.self)
    }

    // Element ids.
    static let segment: UInt32 = 0x1853_8067
    static let info: UInt32 = 0x1549_A966
    static let timecodeScale: UInt32 = 0x2A_D7B1
    static let duration: UInt32 = 0x4489
    static let tracks: UInt32 = 0x1654_AE6B
    static let trackEntry: UInt32 = 0xAE
    static let trackNumber: UInt32 = 0xD7
    static let trackType: UInt32 = 0x83
    static let codecId: UInt32 = 0x86
    static let codecPrivate: UInt32 = 0x63A2
    static let codecDelay: UInt32 = 0x56AA
    static let audio: UInt32 = 0xE1
    static let samplingFrequency: UInt32 = 0xB5
    static let channels: UInt32 = 0x9F
    static let cluster: UInt32 = 0x1F43_B675
    static let timecode: UInt32 = 0xE7
    static let simpleBlock: UInt32 = 0xA3
    static let blockGroup: UInt32 = 0xA0
    static let block: UInt32 = 0xA1
    static let discardPadding: UInt32 = 0x75A2

    mutating func readAudio() throws -> WebMAudio {
        var out = WebMAudio()
        var scale: Int64 = 1_000_000
        var audioTrack: UInt64?
        var clusterTime: Int64 = 0
        // Walk down into containers, over everything else.
        let containers: Set<UInt32> = [Self.segment, Self.info, Self.tracks, Self.trackEntry, Self.audio, Self.cluster, Self.blockGroup]
        var pendingTrack: (number: UInt64, type: UInt64, codec: String, priv: Data, delay: Int64, rate: Double, channels: Int)?
        var trackEnds: [Int] = []
        var groupBlock: Block?

        func flushTrack() {
            guard let t = pendingTrack else { return }
            if audioTrack == nil && (t.type == 2 || t.codec.hasPrefix("A_")) {
                audioTrack = t.number
                out.codecId = t.codec
                out.codecPrivate = t.priv
                out.codecDelayNs = t.delay
                out.sampleRate = t.rate
                out.channels = t.channels
            }
            pendingTrack = nil
        }

        while pos < end {
            while let trackEnd = trackEnds.last, pos >= trackEnd {
                trackEnds.removeLast()
                flushTrack()
            }
            guard let e = element() else { break }
            if e.id == Self.trackEntry {
                pendingTrack = (0, 0, "", Data(), 0, 48000, 2)
                if let size = e.size { trackEnds.append(e.start + size) }
                continue
            }
            if containers.contains(e.id) {
                if e.id == Self.blockGroup, let g = groupBlock {
                    appendFrames(g, to: &out, audioTrack: audioTrack)
                    groupBlock = nil
                }
                continue
            }
            let next = e.size.map { e.start + $0 } ?? end
            switch e.id {
            case Self.timecodeScale:
                let value = uint(e)
                if (1...1_000_000_000).contains(value) { scale = Int64(value) }
            case Self.duration:
                let ns = float(e) * Double(scale)
                if ns.isFinite, ns > 0, ns < 9e18 { out.durationNs = Int64(ns) }
            case Self.trackNumber: pendingTrack?.number = uint(e)
            case Self.trackType: pendingTrack?.type = uint(e)
            case Self.codecId: pendingTrack?.codec = string(e)
            case Self.codecPrivate: pendingTrack?.priv = Data([UInt8](bytes[e.start..<next]))
            case Self.codecDelay: pendingTrack?.delay = shortTime(Int64(clamping: uint(e)))
            case Self.samplingFrequency:
                let rate = float(e)
                if rate.isFinite, (1...768_000).contains(rate) { pendingTrack?.rate = rate }
            case Self.channels: pendingTrack?.channels = Int(min(255, max(1, uint(e))))
            case Self.timecode: clusterTime = Int64(clamping: uint(e))
            case Self.discardPadding: out.discardPaddingNs = max(out.discardPaddingNs, shortTime(sint(e)))
            case Self.simpleBlock, Self.block:
                flushTrack()
                if let parsed = parseBlock(from: e.start, to: next, clusterTime: clusterTime, scale: scale) {
                    if e.id == Self.block {
                        if let g = groupBlock { appendFrames(g, to: &out, audioTrack: audioTrack) }
                        groupBlock = parsed
                    } else {
                        appendFrames(parsed, to: &out, audioTrack: audioTrack)
                    }
                }
            default:
                break
            }
            pos = next
        }
        flushTrack()
        if let g = groupBlock { appendFrames(g, to: &out, audioTrack: audioTrack) }
        guard audioTrack != nil, !out.packets.isEmpty else { throw KultrError("The WebM file has no audio.") }
        return out
    }

    private struct Block {
        let track: UInt64
        let time: Int64
        let frames: [Data]
    }

    private func appendFrames(_ block: Block, to out: inout WebMAudio, audioTrack: UInt64?) {
        guard let audioTrack, block.track == audioTrack else { return }
        for (i, frame) in block.frames.enumerated() {
            // Laced frames share the block's time; spread them evenly is not needed for Opus (each packet knows its length).
            out.packets.append(WebMAudio.Packet(data: frame, timeNs: block.time + Int64(i)))
        }
    }

    private func parseBlock(from: Int, to limit: Int, clusterTime: Int64, scale: Int64) -> Block? {
        let b = bytes
        var r = EBMLReader(b, from: from, to: limit)
        guard let (track, _) = r.vint(keepMarker: false), r.pos + 3 <= limit else { return nil }
        let relative = Int64(Int16(bitPattern: UInt16(b[r.pos]) << 8 | UInt16(b[r.pos + 1])))
        let flags = b[r.pos + 2]
        r.pos += 3
        let (units, tooLate) = clusterTime.addingReportingOverflow(relative)
        let (time, tooLong) = units.multipliedReportingOverflow(by: scale)
        // Room above for the laced frames' own times.
        guard !tooLate, !tooLong, time < Int64.max - 1024 else { return nil }
        let lacing = (flags >> 1) & 0x03
        if lacing == 0 { return Block(track: track, time: time, frames: [b[r.pos..<limit]]) }
        guard r.pos < limit else { return nil }
        let count = Int(b[r.pos]) + 1
        r.pos += 1
        var sizes: [Int] = []
        switch lacing {
        case 1: // Xiph
            for _ in 0..<(count - 1) {
                var size = 0
                while r.pos < limit {
                    let v = Int(b[r.pos])
                    r.pos += 1
                    size += v
                    if v != 255 { break }
                }
                sizes.append(size)
            }
        case 3: // EBML
            guard let (first, _) = r.vint(keepMarker: false) else { return nil }
            var last = Int(first)
            guard last <= limit - from else { return nil }
            sizes.append(last)
            for _ in 1..<max(1, count - 1) where count > 2 {
                guard let (raw, length) = r.vint(keepMarker: false) else { return nil }
                let bias = (Int64(1) << (7 * Int64(length) - 1)) - 1
                last += Int(Int64(raw) - bias)
                guard (0...(limit - from)).contains(last) else { return nil }
                sizes.append(last)
            }
        default: // fixed
            let each = (limit - r.pos) / count
            sizes = Array(repeating: each, count: count - 1)
        }
        let used = sizes.reduce(0, +)
        sizes.append(limit - r.pos - used)
        var frames: [Data] = []
        var p = r.pos
        for s in sizes {
            guard s >= 0, p + s <= limit else { return nil }
            frames.append(b[p..<(p + s)])
            p += s
        }
        return Block(track: track, time: time, frames: frames)
    }
}
