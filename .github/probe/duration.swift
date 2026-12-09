// Temporary: how AVFoundation reads the length of YouTube-packaged DASH audio.
import AVFoundation
import Foundation

let base = "https://yt-dash-mse-test.commondatastorage.googleapis.com/media/"
let names = CommandLine.arguments.dropFirst()

final class Loader: NSObject, AVAssetResourceLoaderDelegate {
    let remote: URL
    let data: Data
    let type: String
    init(remote: URL, data: Data, type: String) { self.remote = remote; self.data = data; self.type = type }
    func resourceLoader(_ r: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource l: AVAssetResourceLoadingRequest) -> Bool {
        if let info = l.contentInformationRequest {
            info.contentType = type
            info.contentLength = Int64(data.count)
            info.isByteRangeAccessSupported = true
        }
        if let d = l.dataRequest {
            let from = Int(d.currentOffset > 0 ? d.currentOffset : d.requestedOffset)
            let to = d.requestsAllDataToEndOfResource ? data.count : min(data.count, Int(d.requestedOffset) + d.requestedLength)
            if to > from { d.respond(with: data.subdata(in: from..<to)) }
        }
        l.finishLoading()
        return true
    }
}

func itemDuration(_ asset: AVURLAsset) -> String {
    let item = AVPlayerItem(asset: asset)
    let player = AVPlayer(playerItem: item)
    let until = Date().addingTimeInterval(20)
    while item.status == .unknown && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    _ = player
    return item.status == .readyToPlay ? String(format: "%.2f", item.duration.seconds) : "status \(item.status.rawValue) \(item.error.map { "\($0)" } ?? "")"
}

func be32(_ d: Data, _ o: Int) -> Int { d[o..<o+4].reduce(0) { $0 << 8 | Int($1) } }
func put32(_ d: inout Data, _ o: Int, _ v: Int) { for i in 0..<4 { d[o + i] = UInt8((v >> (8 * (3 - i))) & 0xff) } }
func find(_ d: Data, _ type: String) -> Int? { d.range(of: type.data(using: .ascii)!).map { $0.lowerBound - 4 } }

/** Variants of a YouTube DASH file, to see which one AVFoundation reads as twice as long. */
func variant(_ src: Data, _ kind: String) -> Data {
    var d = src
    guard let mvhd = find(d, "mvhd"), let tkhd = find(d, "tkhd"), let mdhd = find(d, "mdhd"), let sidx = find(d, "sidx") else { return d }
    let timescale = be32(d, sidx + 16)
    var total = 0
    let refs = be32(d, sidx + 28) & 0xffff
    for i in 0..<refs { total += be32(d, sidx + 32 + 12 * i + 4) }
    let mvTs = be32(d, mvhd + 20)
    if kind.contains("durations") || kind.contains("mvhd") { put32(&d, mvhd + 24, total * mvTs / timescale) }
    if kind.contains("durations") || kind.contains("tkhd") { put32(&d, tkhd + 28, total * mvTs / timescale) }
    if kind.contains("durations") || kind.contains("mdhd") { put32(&d, mdhd + 24, total) }
    if kind.contains("mehd"), let mvex = find(d, "mvex"), let moov = find(d, "moov") {
        var mehd = Data([0, 0, 0, 16]) + "mehd".data(using: .ascii)! + Data([0, 0, 0, 0, 0, 0, 0, 0])
        put32(&mehd, 12, total * mvTs / timescale)
        d.insert(contentsOf: mehd, at: mvex + 8)
        put32(&d, mvex, be32(d, mvex) + 16)
        put32(&d, moov, be32(d, moov) + 16)
    }
    return d
}

func run() async {
    for spec in names {
        let parts = spec.split(separator: "+").map(String.init)
        let name = parts[0]
        let kind = parts.dropFirst().joined(separator: "+")
        let url = URL(string: base + name)!
        let local = FileManager.default.temporaryDirectory.appendingPathComponent((kind.isEmpty ? "" : kind + "-") + name)
        guard let raw = try? Data(contentsOf: url) else { print(name, "download failed"); continue }
        var data = kind.isEmpty ? raw : variant(raw, kind)
        if kind.contains("mend") {
            let fixes = MP4Header.fixes(data.prefix(4096))
            print("  mending \(fixes.count) field(s)")
            data = MP4Header.apply(fixes, to: data, at: 0)
        }
        try? data.write(to: local)
        print("== \(spec)")
        let fileAsset = AVURLAsset(url: local)
        let d1 = (try? await fileAsset.load(.duration).seconds) ?? -1
        print("  local asset duration: \(String(format: "%.2f", d1))")
        if let track = try? await fileAsset.loadTracks(withMediaType: .audio).first {
            let tr = (try? await track.load(.timeRange)).map { String(format: "%.2f..%.2f", $0.start.seconds, $0.end.seconds) } ?? "?"
            let fd = try? await track.load(.formatDescriptions)
            let asbd = fd?.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
            print("  track timeRange: \(tr) rate \(asbd?.mSampleRate ?? 0) fpp \(asbd?.mFramesPerPacket ?? 0) fmt \(asbd?.mFormatID ?? 0)")
            if let reader = try? AVAssetReader(asset: fileAsset) {
                let out = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
                reader.add(out)
                reader.startReading()
                var last = CMTime.zero
                var n = 0
                var first: CMTime?
                while let b = out.copyNextSampleBuffer() {
                    if first == nil, CMSampleBufferGetNumSamples(b) > 0 { first = CMSampleBufferGetPresentationTimeStamp(b) }
                    let end = CMTimeAdd(CMSampleBufferGetPresentationTimeStamp(b), CMSampleBufferGetDuration(b))
                    if end.isValid { last = end }
                    n += CMSampleBufferGetNumSamples(b)
                }
                print("  samples: \(n), first \(String(format: "%.2f", first?.seconds ?? -1)), end \(String(format: "%.2f", last.seconds))")
            }
        }
        print("  local item duration: \(itemDuration(fileAsset))")
        if kind.isEmpty { print("  https item duration: \(itemDuration(AVURLAsset(url: url)))") }
        for type in ["com.apple.m4a-audio"] {
            var c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            c.scheme = "probe-stream"
            let asset = AVURLAsset(url: c.url!)
            let loader = Loader(remote: url, data: data, type: type)
            asset.resourceLoader.setDelegate(loader, queue: DispatchQueue(label: "probe"))
            print("  resource-loader item duration (\(type)): \(itemDuration(asset))")
            _ = loader
        }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("out-" + local.lastPathComponent.replacingOccurrences(of: ".mp4", with: ".m4a"))
        try? FileManager.default.removeItem(at: out)
        if let s = AVAssetExportSession(asset: fileAsset, presetName: AVAssetExportPresetPassthrough) {
            s.outputURL = out
            s.outputFileType = .m4a
            await s.export()
            let d = (try? await AVURLAsset(url: out).load(.duration).seconds) ?? -1
            print("  passthrough export: \(s.status.rawValue) duration \(String(format: "%.2f", d))")
        }
    }
}

let done = DispatchSemaphore(value: 0)
Task { await run(); done.signal() }
while done.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
