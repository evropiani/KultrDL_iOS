import AVFoundation
import Foundation
import KultrDLCore
import MediaPlayer
import Observation
import UIKit

enum RepeatMode: String, Codable {
    case off, all, one
}

struct QueueEntry: Identifiable, Equatable {
    let index: Int
    let track: Track
    /** Added by Karousel, not by the user. */
    var karousel = false
    var id: String { "\(index):\(track.id)" }
}

/** The shuffle button's states, in the order a tap moves through them. */
enum ShuffleMode {
    case off, shuffle, karousel
}

struct PlayerUiState: Equatable {
    var current: Track?
    var index = -1
    var queue: [Track] = []
    var playWhenReady = false
    var isPlaying = false
    var buffering = false
    var ended = false
    var durationMs: Int64 = 0
    var shuffle = false
    var repeatMode: RepeatMode = .off
    /** Ids of the songs Karousel added. */
    var karousel: Set<String> = []

    var upNext: [QueueEntry] {
        guard index >= 0 else { return [] }
        return queue.enumerated().dropFirst(index + 1).map { QueueEntry(index: $0.offset, track: $0.element, karousel: karousel.contains($0.element.id)) }
    }
}

/** How the song now loaded is being listened to, for the listening log. */
private struct Listen {
    let track: Track
    let startedAt: Int64
    var listenedMs: Int64 = 0
    var playingSince: Date?
    var durationMs: Int64?
}

/** What is saved so the queue is there again next time. */
private struct SavedQueue: Codable {
    var queue: [Track]
    var original: [Track]?
    var index: Int
    var positionMs: Int64
    var shuffle: Bool
    var repeatMode: RepeatMode
    /** Ids of the songs Karousel added. */
    var karousel: [String]?
}

/**
 * Playback: a queue of tracks played one after the other with AVPlayer,
 * each resolved when its turn comes (its downloaded file, or its stream),
 * with Control Center, the lock screen, AirPlay and headphone buttons.
 * The next two songs are got ready while one plays, and with Karousel on,
 * similar music is added as the queue runs out.
 */
@MainActor
@Observable
final class PlayerController {
    private(set) var state = PlayerUiState()

    @ObservationIgnored private unowned let graph: AppGraph
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var loader: ChunkedStream?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var loadToken = UUID()
    @ObservationIgnored private var timeObserver: NSKeyValueObservation?
    @ObservationIgnored private var statusObserver: NSKeyValueObservation?
    @ObservationIgnored private var itemObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var original: [Track]?
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var pendingPositionMs: Int64 = 0
    /** How long the stream now loaded plays, as its site said. */
    @ObservationIgnored private var streamLengthMs: Int64?
    /** Where the song now loaded really ends, when AVFoundation thinks it's longer (see PlaybackLength). */
    @ObservationIgnored private var endMs: Int64?
    @ObservationIgnored private var refused = false
    @ObservationIgnored private var countedPlay = false
    @ObservationIgnored private var failuresInARow = 0
    @ObservationIgnored private var artworkFor: String?
    @ObservationIgnored private var artwork: MPMediaItemArtwork?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var listen: Listen?
    @ObservationIgnored private var topping: Task<Void, Never>?
    /** The song Karousel last found nothing for, so it doesn't ask again for the same one. */
    @ObservationIgnored private var nothingFor: String?

    init(graph: AppGraph) {
        self.graph = graph
    }

    func start() {
        player.automaticallyWaitsToMinimizeStalling = true
        timeObserver = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            Task { @MainActor in self?.timeControlChanged(status) }
        }
        setUpRemoteCommands()
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let info = note.userInfo
            MainActor.assumeIsolated { self?.interrupted(info) }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap { AVAudioSession.RouteChangeReason(rawValue: $0) }
            MainActor.assumeIsolated {
                if reason == .oldDeviceUnavailable { self?.pause() }
            }
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.saveNow()
                if let store = self?.graph.listening { Task { await store.saveNow() } }
            }
        }
        restore()
    }

    // ------------------------------------------------------------- queue --

    func play(_ tracks: [Track], startIndex: Int = 0, shuffle: Bool = false) {
        guard !tracks.isEmpty else { return }
        graph.library.remember(tracks)
        if shuffle {
            original = tracks
            state.queue = tracks.shuffled()
            state.index = 0
        } else {
            original = nil
            state.queue = tracks
            state.index = min(max(0, startIndex), tracks.count - 1)
        }
        state.shuffle = shuffle
        state.karousel = []
        nothingFor = nil
        state.current = state.queue[state.index]
        failuresInARow = 0
        load(autoplay: true)
        queueChanged()
    }

    func playNext(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        if state.queue.isEmpty {
            play(tracks)
            return
        }
        graph.library.remember(tracks)
        state.queue.insert(contentsOf: tracks, at: state.index + 1)
        original?.append(contentsOf: tracks)
        queueChanged()
    }

    func enqueue(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        if state.queue.isEmpty {
            play(tracks)
            return
        }
        graph.library.remember(tracks)
        // Before what Karousel added: the user's own picks come first.
        let firstKarousel = state.queue.indices.first { $0 > state.index && state.karousel.contains(state.queue[$0].id) }
        state.queue.insert(contentsOf: tracks, at: firstKarousel ?? state.queue.count)
        original?.append(contentsOf: tracks)
        queueChanged()
    }

    /** A song chosen in the queue: the one playing counts as skipped if it had only just started. */
    func choose(_ index: Int) {
        endListen(finished: false, skipped: true)
        jumpTo(index)
    }

    func jumpTo(_ index: Int) {
        guard state.queue.indices.contains(index) else { return }
        state.index = index
        state.current = state.queue[index]
        failuresInARow = 0
        load(autoplay: true)
        queueChanged()
    }

    func remove(_ index: Int) {
        guard state.queue.indices.contains(index), index != state.index else { return }
        let removed = state.queue.remove(at: index)
        if let at = original?.firstIndex(where: { $0.id == removed.id }) { original?.remove(at: at) }
        if index < state.index { state.index -= 1 }
        queueChanged()
    }

    func move(_ from: Int, _ to: Int) {
        guard state.queue.indices.contains(from), state.queue.indices.contains(to), from != to else { return }
        let track = state.queue.remove(at: from)
        state.queue.insert(track, at: to)
        if from == state.index {
            state.index = to
        } else if from < state.index && to >= state.index {
            state.index -= 1
        } else if from > state.index && to <= state.index {
            state.index += 1
        }
        queueChanged()
    }

    func clearUpcoming() {
        guard state.index >= 0, state.index + 1 < state.queue.count else { return }
        state.queue.removeSubrange((state.index + 1)...)
        original = nil
        queueChanged()
    }

    func setShuffle(_ on: Bool) {
        guard on != state.shuffle else { return }
        if on {
            original = state.queue
            if state.index >= 0 {
                let head = Array(state.queue.prefix(state.index + 1))
                let rest = state.queue.dropFirst(state.index + 1)
                // Karousel's songs play after everything else.
                let mine = rest.filter { !state.karousel.contains($0.id) }.shuffled()
                let theirs = rest.filter { state.karousel.contains($0.id) }
                state.queue = head + mine + theirs
            }
        } else if let original {
            let currentId = state.current?.id
            state.queue = original
            state.index = original.firstIndex { $0.id == currentId } ?? 0
            self.original = nil
        }
        state.shuffle = on
        queueChanged()
    }

    func cycleRepeat() {
        switch state.repeatMode {
        case .off: state.repeatMode = .all
        case .all: state.repeatMode = .one
        case .one: state.repeatMode = .off
        }
        queueChanged()
    }

    // ----------------------------------------------------------- Karousel --

    var shuffleMode: ShuffleMode {
        if graph.settings.settings.karousel { return .karousel }
        return state.shuffle ? .shuffle : .off
    }

    /**
     * The shuffle button: off → shuffle → Karousel → off. Karousel keeps shuffle
     * as it was and turns repeat off, since a repeating queue never runs out.
     */
    @discardableResult
    func cycleShuffle() -> ShuffleMode {
        switch shuffleMode {
        case .off:
            setShuffle(true)
            return .shuffle
        case .shuffle:
            if state.repeatMode != .off { state.repeatMode = .off }
            graph.settings.update { $0.karousel = true }
            nothingFor = nil
            queueChanged()
            return .karousel
        case .karousel:
            graph.settings.update { $0.karousel = false }
            dropKarousel()
            setShuffle(false)
            queueChanged()
            return .off
        }
    }

    /**
     * With Karousel on, when the song playing is the last or next to last (or the
     * queue has ended), adds music like what has been playing, and carries on
     * playing if it had stopped. Repeat keeps the queue going by itself, so
     * Karousel waits while it's on.
     */
    private func topUp() {
        guard graph.settings.settings.karousel, state.repeatMode == .off, topping == nil,
              state.index >= 0, state.index < state.queue.count, let current = state.current
        else { return }
        guard state.ended || state.queue.count - state.index - 1 <= 1, nothingFor != current.id else { return }
        // The song playing and the ones before it, and a couple the user queued themselves, to stay close to where the music started.
        let before: [Track] = Array(state.queue[max(0, state.index - 4)..<state.index].reversed())
        let chosen: [Track] = Array(state.queue.filter { !state.karousel.contains($0.id) }.shuffled().prefix(2))
        var seen = Set<String>()
        let seeds: [Track] = ([current] + before + chosen).filter { seen.insert($0.id).inserted }
        let queued = Set(state.queue.map { Keys.track($0.artist, $0.title) })
        topping = Task { [weak self] in
            guard let self else { return }
            let more = await self.graph.recommender.karousel(seeds: seeds, exclude: queued)
            guard !Task.isCancelled else { return }
            self.topping = nil
            guard self.graph.settings.settings.karousel, !self.state.queue.isEmpty else { return }
            if more.isEmpty {
                self.nothingFor = current.id
                print("KultrDL: Karousel: found nothing to add")
                return
            }
            self.nothingFor = nil
            self.graph.library.remember(more)
            let start = self.state.queue.count
            let stopped = self.state.ended
            self.state.queue.append(contentsOf: more)
            self.original?.append(contentsOf: more)
            self.state.karousel.formUnion(more.map(\.id))
            print("KultrDL: Karousel: queued \(more.count) songs: \(more.prefix(3).map { "\($0.artist) – \($0.title)" }.joined(separator: ", "))…")
            self.queueChanged()
            if stopped { self.jumpTo(start) }
        }
    }

    /** Karousel off: its songs that haven't played yet leave the queue. */
    private func dropKarousel() {
        topping?.cancel()
        topping = nil
        nothingFor = nil
        guard state.index >= 0, !state.karousel.isEmpty else { return }
        let dropped = state.karousel
        let head = state.queue.prefix(state.index + 1)
        state.queue = Array(head) + state.queue.dropFirst(state.index + 1).filter { !dropped.contains($0.id) }
        original = original.map { list in list.filter { !dropped.contains($0.id) || head.contains($0) } }
        state.karousel.formIntersection(head.map(\.id))
    }

    /** The next two songs, in the order they'll play, made ready to start at once (see StreamResolver.prefetch). */
    private func readyAhead() {
        guard loaded, player.currentItem?.status == .readyToPlay, state.repeatMode != .one, state.index >= 0 else { return }
        var ahead: [Track] = []
        var i = state.index
        for _ in 0..<2 {
            i += 1
            if i >= state.queue.count {
                guard state.repeatMode == .all else { break }
                i = 0
            }
            if i == state.index { break }
            ahead.append(state.queue[i])
        }
        for track in ahead where !graph.taste.blocks.blocks(track) { graph.resolver.prefetch(track) }
    }

    func stop() {
        endListen(finished: false, skipped: false)
        topping?.cancel()
        topping = nil
        teardown()
        state = PlayerUiState()
        original = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        queueChanged()
    }

    // ---------------------------------------------------------- transport --

    func toggle() {
        if state.playWhenReady && !state.ended { pause() } else { resume() }
    }

    /** Play, picking up a restored queue where it was left. */
    func resume() {
        guard state.current != nil else { return }
        if state.ended {
            state.ended = false
            seekTo(0)
        }
        if !loaded || player.currentItem == nil || player.currentItem?.status == .failed {
            // A song that failed starts over, as if it had been picked again.
            failuresInARow = 0
            load(autoplay: true, at: pendingPositionMs)
            return
        }
        activateSession()
        state.playWhenReady = true
        player.play()
        updateNowPlaying()
    }

    func pause() {
        state.playWhenReady = false
        player.pause()
        updateNowPlaying()
        scheduleSave()
    }

    func next() {
        guard !state.queue.isEmpty else { return }
        endListen(finished: false, skipped: true)
        if state.index + 1 < state.queue.count {
            jumpTo(state.index + 1)
        } else if state.repeatMode == .all {
            jumpTo(0)
        }
    }

    func previous() {
        if positionMs() > 4000 || state.index <= 0 {
            seekTo(0)
        } else {
            endListen(finished: false, skipped: true)
            jumpTo(state.index - 1)
        }
    }

    func seekTo(_ ms: Int64) {
        var target = max(0, ms)
        if let endMs { target = min(target, max(0, endMs - 250)) }
        if !loaded {
            pendingPositionMs = target
            return
        }
        player.seek(to: CMTime(value: target, timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.updateNowPlaying() }
        }
    }

    func positionMs() -> Int64 {
        guard loaded else { return pendingPositionMs }
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? Int64(seconds * 1000) : 0
    }

    // ------------------------------------------------------------ loading --

    private func teardown() {
        loadTask?.cancel()
        loadTask = nil
        loadToken = UUID()
        for token in itemObservers { NotificationCenter.default.removeObserver(token) }
        itemObservers = []
        statusObserver?.invalidate()
        statusObserver = nil
        player.replaceCurrentItem(with: nil)
        loader?.invalidate()
        loader = nil
        loaded = false
        streamLengthMs = nil
        endMs = nil
    }

    private func load(autoplay: Bool, at positionMs: Int64 = 0) {
        teardown()
        guard let track = state.current else { return }
        // Songs by blocked artists (or with them on) are passed over, wherever they came from.
        if graph.taste.blocks.blocks(track) {
            if state.index + 1 < state.queue.count {
                state.index += 1
                state.current = state.queue[state.index]
                load(autoplay: autoplay)
            } else {
                endListen(finished: false, skipped: false)
                state.playWhenReady = false
                state.buffering = false
                state.ended = true
                updateNowPlaying()
            }
            return
        }
        if listen?.track.id != track.id {
            endListen(finished: false, skipped: false)
            listen = Listen(track: track, startedAt: nowMs())
        }
        state.durationMs = track.durationMs ?? 0
        state.ended = false
        state.buffering = true
        state.playWhenReady = autoplay
        pendingPositionMs = positionMs
        refused = false
        countedPlay = false
        updateNowPlaying()
        let token = loadToken
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let resolved = try await self.graph.resolver.prepare(track)
                guard self.loadToken == token else { return }
                self.attach(resolved, autoplay: autoplay, at: positionMs)
            } catch {
                guard self.loadToken == token, !(error is CancellationError) else { return }
                self.failed(track, error)
            }
        }
        topUp()
    }

    private func attach(_ resolved: StreamResolver.Resolved, autoplay: Bool, at positionMs: Int64) {
        let item: AVPlayerItem
        streamLengthMs = nil
        endMs = nil
        switch resolved {
        case .local(let url), .direct(let url):
            item = AVPlayerItem(url: url)
        case .remote(let stream):
            streamLengthMs = stream.durationMs
            guard let url = URL(string: stream.url) else {
                if let track = state.current { failed(track, KultrError("The stream's address is broken.")) }
                return
            }
            if stream.kind == .hls {
                var headers = stream.headers
                if headers["User-Agent"] == nil { headers["User-Agent"] = Http.browserUserAgent }
                let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
                item = AVPlayerItem(asset: asset)
            } else if let chunked = ChunkedStream(stream: stream, onRefused: { [weak self] _ in
                Task { @MainActor in self?.refused = true }
            }) {
                loader = chunked
                item = AVPlayerItem(asset: chunked.asset)
            } else {
                item = AVPlayerItem(url: url)
            }
        }
        item.preferredForwardBufferDuration = 30
        statusObserver = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let status = item.status
            let error = item.error
            let duration = item.duration.seconds
            let id = ObjectIdentifier(item)
            Task { @MainActor in self?.itemStatusChanged(status, error: error, duration: duration, item: id) }
        }
        let center = NotificationCenter.default
        itemObservers.append(center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reachedEnd() }
        })
        itemObservers.append(center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            MainActor.assumeIsolated { self?.itemFailed(error) }
        })
        player.replaceCurrentItem(with: item)
        loaded = true
        if positionMs > 0 {
            player.seek(to: CMTime(value: positionMs, timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if autoplay {
            activateSession()
            player.play()
        }
    }

    private func itemStatusChanged(_ status: AVPlayerItem.Status, error: Error?, duration: Double, item: ObjectIdentifier) {
        guard let current = player.currentItem, ObjectIdentifier(current) == item else { return }
        switch status {
        case .readyToPlay:
            if duration.isFinite, duration > 0 {
                let reported = Int64(duration * 1000)
                if let real = PlaybackLength.corrected(reportedMs: reported, streamMs: streamLengthMs, catalogueMs: state.current?.durationMs) {
                    // AVFoundation counts this file twice as long as it is, the rest silence: end it where it really ends.
                    print("KultrDL: AVFoundation says \(reported) ms, the file plays \(real) ms; ending it there")
                    endMs = real
                    current.forwardPlaybackEndTime = CMTime(value: real, timescale: 1000)
                    state.durationMs = real
                } else {
                    state.durationMs = reported
                }
                listen?.durationMs = state.durationMs
            }
            updateNowPlaying()
            readyAhead()
        case .failed:
            itemFailed(error)
        default:
            break
        }
    }

    private func itemFailed(_ error: Error?) {
        guard let track = state.current else { return }
        if refused, graph.resolver.refuse(track.id) {
            // YouTube refused this client's stream: ask another, from where it was.
            let at = positionMs()
            graph.messages.show("YouTube refused the stream; trying another way…")
            load(autoplay: state.playWhenReady, at: at)
            return
        }
        failed(track, error ?? KultrError("This track couldn't be played."))
    }

    private func failed(_ track: Track, _ error: Error) {
        state.buffering = false
        failuresInARow += 1
        graph.messages.error("Couldn't play “\(track.title)”: \(describe(error))")
        if failuresInARow < 4, state.playWhenReady, state.index + 1 < state.queue.count {
            jumpToKeepingFailures(state.index + 1)
        } else {
            // The player item is of no use any more: without it, play loads the song again from here.
            let at = positionMs()
            teardown()
            pendingPositionMs = at
            state.playWhenReady = false
            state.isPlaying = false
            updateNowPlaying()
        }
    }

    private func jumpToKeepingFailures(_ index: Int) {
        let failures = failuresInARow
        jumpTo(index)
        failuresInARow = failures
    }

    private func timeControlChanged(_ status: AVPlayer.TimeControlStatus) {
        state.isPlaying = status == .playing
        if status == .playing {
            if listen?.playingSince == nil { listen?.playingSince = Date() }
        } else if let since = listen?.playingSince {
            listen?.listenedMs += Int64(Date().timeIntervalSince(since) * 1000)
            listen?.playingSince = nil
        }
        state.buffering = status == .waitingToPlayAtSpecifiedRate || (!loaded && state.playWhenReady)
        if status == .playing, let track = state.current {
            failuresInARow = 0
            if !countedPlay {
                countedPlay = true
                graph.library.markPlayed(track.id)
                graph.resolver.playing(track.id)
            }
        }
        updateNowPlaying()
    }

    private func reachedEnd() {
        endListen(finished: true, skipped: false)
        switch state.repeatMode {
        case .one:
            if let track = state.current { listen = Listen(track: track, startedAt: nowMs(), playingSince: Date()) }
            seekTo(0)
            player.play()
        case .all where state.index + 1 >= state.queue.count:
            jumpTo(0)
        default:
            if state.index + 1 < state.queue.count {
                jumpTo(state.index + 1)
            } else {
                state.ended = true
                state.playWhenReady = false
                updateNowPlaying()
                topUp()
            }
        }
    }

    // ----------------------------------------------------- listening log --

    /**
     * Logs the song that was loaded: how long it played, and whether it was
     * finished, or skipped by the user soon after it started.
     */
    private func endListen(finished: Bool, skipped userSkipped: Bool) {
        guard var l = listen else { return }
        listen = nil
        if let since = l.playingSince { l.listenedMs += Int64(Date().timeIntervalSince(since) * 1000) }
        let duration = l.durationMs ?? l.track.durationMs
        let completed = finished || (duration.map { $0 > 0 && l.listenedMs >= $0 * 8 / 10 } ?? false)
        let skipped = !completed && userSkipped && l.listenedMs < min(30_000, (duration ?? 60_000) / 2)
        if !skipped && l.listenedMs < 3_000 { return }
        let play = PlayRecord(
            trackId: l.track.id, artist: l.track.artist, title: l.track.title, startedAt: l.startedAt,
            listenedMs: l.listenedMs, durationMs: duration, completed: completed, skipped: skipped
        )
        let store = graph.listening
        Task { await store.record(play) }
    }

    // -------------------------------------------------------------- system --

    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
    }

    private func interrupted(_ info: [AnyHashable: Any]?) {
        guard let raw = info?[AVAudioSessionInterruptionTypeKey] as? UInt, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            if state.playWhenReady { player.pause() }
        case .ended:
            let options = AVAudioSession.InterruptionOptions(rawValue: info?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            if options.contains(.shouldResume), state.playWhenReady { player.play() }
        @unknown default:
            break
        }
    }

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.toggle() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let ms = Int64(event.positionTime * 1000)
            MainActor.assumeIsolated { self?.seekTo(ms) }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let track = state.current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(positionMs()) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: state.isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let album = track.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if state.durationMs > 0 { info[MPMediaItemPropertyPlaybackDuration] = Double(state.durationMs) / 1000 }
        if artworkFor == track.artworkUrl, let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = state.isPlaying ? .playing : (state.playWhenReady ? .interrupted : .paused)
        NowPlayingLink.claim()
        if artworkFor != track.artworkUrl {
            artworkFor = track.artworkUrl
            artwork = nil
            if let url = track.artworkUrl.flatMap(URL.init(string:)) {
                Task { [weak self] in
                    guard let image = await ImageLoader.shared.image(url, pixelSize: 600) else { return }
                    guard let self, self.artworkFor == track.artworkUrl else { return }
                    self.artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                    self.updateNowPlaying()
                }
            }
        }
    }

    // --------------------------------------------------------- persistence --

    private func queueChanged() {
        let ids = Set(state.queue.map(\.id))
        if !state.karousel.isSubset(of: ids) { state.karousel.formIntersection(ids) }
        updateNowPlaying()
        scheduleSave()
        readyAhead()
        topUp()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        saveTask?.cancel()
        let saved = SavedQueue(
            queue: Array(state.queue.prefix(2000)), original: original.map { Array($0.prefix(2000)) },
            index: state.index, positionMs: positionMs(), shuffle: state.shuffle, repeatMode: state.repeatMode,
            karousel: Array(state.karousel)
        )
        Storage.save(saved, "player.json")
    }

    /** The queue as it was, paused, so play (here or on headphones) picks it up. */
    private func restore() {
        guard let saved = Storage.load(SavedQueue.self, "player.json"), saved.queue.indices.contains(saved.index) else { return }
        state.queue = saved.queue
        state.index = saved.index
        state.current = saved.queue[saved.index]
        state.shuffle = saved.shuffle
        state.repeatMode = saved.repeatMode
        state.karousel = Set(saved.karousel ?? [])
        state.durationMs = state.current?.durationMs ?? 0
        original = saved.original
        pendingPositionMs = saved.positionMs
        updateNowPlaying()
    }
}
