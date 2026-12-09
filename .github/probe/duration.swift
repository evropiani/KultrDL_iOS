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

func run() async {
    for name in names {
        let url = URL(string: base + name)!
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else { print(name, "download failed"); continue }
        try? data.write(to: local)
        print("== \(name) (\(data.count) bytes)")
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
                while let b = out.copyNextSampleBuffer() {
                    let end = CMTimeAdd(CMSampleBufferGetPresentationTimeStamp(b), CMSampleBufferGetDuration(b))
                    if end.isValid { last = end }
                    n += CMSampleBufferGetNumSamples(b)
                }
                print("  samples: \(n), end \(String(format: "%.2f", last.seconds))")
            }
        }
        print("  local item duration: \(itemDuration(fileAsset))")
        print("  https item duration: \(itemDuration(AVURLAsset(url: url)))")
        for type in ["com.apple.m4a-audio", "public.mpeg-4"] {
            var c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            c.scheme = "probe-stream"
            let asset = AVURLAsset(url: c.url!)
            let loader = Loader(remote: url, data: data, type: type)
            asset.resourceLoader.setDelegate(loader, queue: DispatchQueue(label: "probe"))
            print("  resource-loader item duration (\(type)): \(itemDuration(asset))")
            _ = loader
        }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("out-" + name.replacingOccurrences(of: ".mp4", with: ".m4a"))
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
