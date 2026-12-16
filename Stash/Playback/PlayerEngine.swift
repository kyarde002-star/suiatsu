import Foundation
import AVFoundation
import MediaPlayer
import SwiftData
import UIKit

enum RepeatMode: String { case off, all, one }

/// The player: an AVPlayer driven like the Android Media3 session — a queue, shuffle,
/// repeat, background audio, lock-screen and Control Center controls.
@MainActor
final class PlayerEngine: ObservableObject {
    static let shared = PlayerEngine()

    @Published private(set) var queue: [QueueItem] = []
    @Published private(set) var index: Int = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var sourceLabel: String?
    @Published private(set) var errorMessage: String?
    @Published var shuffle = false { didSet { reshuffle() } }
    @Published var repeatMode: RepeatMode = .off
    @Published private(set) var contextName: String = ""

    var current: QueueItem? { order.indices.contains(index) ? queue[order[index]] : nil }
    var upNext: [QueueItem] { order.indices.contains(index + 1) ? order[(index + 1)...].map { queue[$0] } : [] }

    private let player = AVPlayer()
    private var order: [Int] = []
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    private var loadTask: Task<Void, Never>?
    private var artworkCache: [String: MPMediaItemArtwork] = [:]
    private var prefetched: [String: StreamSource] = [:]

    private init() {
        player.automaticallyWaitsToMinimizeStalling = true
        configureSession()
        configureRemoteCommands()
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t) }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { self?.handleInterruption(note) }
        }
    }

    // MARK: Public controls

    func play(_ items: [QueueItem], startAt: Int = 0, context: String = "") {
        guard !items.isEmpty else { return }
        queue = items
        contextName = context
        order = Array(items.indices)
        if shuffle {
            var rest = order.filter { $0 != startAt }.shuffled()
            rest.insert(startAt, at: 0)
            order = rest
            index = 0
        } else {
            index = min(max(startAt, 0), items.count - 1)
        }
        prefetched.removeAll()
        load()
    }

    func playNext(_ item: QueueItem) {
        guard !queue.isEmpty else { play([item]); return }
        queue.append(item)
        order.insert(queue.count - 1, at: index + 1)
    }

    func addToQueue(_ item: QueueItem) {
        guard !queue.isEmpty else { play([item]); return }
        queue.append(item)
        order.append(queue.count - 1)
    }

    func togglePlay() { isPlaying ? pause() : resume() }

    func resume() {
        if player.currentItem == nil, current != nil { load(); return }
        player.play()
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        player.pause()
        isPlaying = false
        updateNowPlaying()
    }

    func next() {
        if index + 1 < order.count { index += 1 }
        else if repeatMode == .all { index = 0 }
        else { pause(); seek(to: 0); return }
        load()
    }

    func previous() {
        if position > 3 || index == 0 { seek(to: 0); return }
        index -= 1
        load()
    }

    func jump(toUpNext offset: Int) {
        let target = index + 1 + offset
        guard order.indices.contains(target) else { return }
        index = target
        load()
    }

    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        position = seconds
        updateNowPlaying()
    }

    func cycleRepeat() {
        repeatMode = switch repeatMode { case .off: .all; case .all: .one; case .one: .off }
    }

    // MARK: Loading

    private func load() {
        guard let item = current else { return }
        loadTask?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        isBuffering = true
        errorMessage = nil
        position = 0
        duration = Double(item.durationMs) / 1000
        sourceLabel = nil
        updateNowPlaying()

        if item.localFile == nil, DownloadManager.shared.isOnCellular, !AppSettings.shared.streamOnCellular {
            isBuffering = false
            errorMessage = "Streaming on cellular is off (Settings › Network)."
            return
        }
        let preferLossless = AppSettings.shared.downloadQuality == .lossless
        loadTask = Task { [weak self] in
            do {
                let source: StreamSource
                if let cached = self?.takePrefetched(item.key) { source = cached }
                else { source = try await StreamResolver.shared.resolve(item, preferLossless: preferLossless) }
                guard !Task.isCancelled, let self else { return }
                self.start(source, for: item)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.isBuffering = false
                self.errorMessage = "\(item.title): \(error.localizedDescription)"
                // Skip what can't be played rather than stopping the queue.
                if self.index + 1 < self.order.count {
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    if !Task.isCancelled { self.next() }
                }
            }
        }
    }

    private func takePrefetched(_ key: String) -> StreamSource? { prefetched.removeValue(forKey: key) }

    private func start(_ source: StreamSource, for item: QueueItem) {
        let asset = AVURLAsset(url: source.url, options: source.headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": source.headers])
        let playerItem = AVPlayerItem(asset: asset)
        playerItem.preferredForwardBufferDuration = 30
        statusObservation = playerItem.observe(\.status) { [weak self] observed, _ in
            Task { @MainActor in
                guard let self else { return }
                if observed.status == .failed {
                    self.errorMessage = observed.error?.localizedDescription ?? "Playback failed"
                    self.isBuffering = false
                } else if observed.status == .readyToPlay {
                    self.isBuffering = false
                    let d = observed.duration.seconds
                    if d.isFinite, d > 0 { self.duration = d }
                    self.updateNowPlaying()
                }
            }
        }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: playerItem, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.itemFinished() }
        }
        player.replaceCurrentItem(with: playerItem)
        player.play()
        isPlaying = true
        sourceLabel = source.label
        recordPlay(item, source: source)
        updateNowPlaying()
        prefetchNext()
    }

    private func prefetchNext() {
        guard order.indices.contains(index + 1) else { return }
        let nextItem = queue[order[index + 1]]
        guard nextItem.localFile == nil, prefetched[nextItem.key] == nil else { return }
        let preferLossless = AppSettings.shared.downloadQuality == .lossless
        Task { [weak self] in
            if let s = try? await StreamResolver.shared.resolve(nextItem, preferLossless: preferLossless) {
                self?.prefetched[nextItem.key] = s
            }
        }
    }

    private func itemFinished() {
        if repeatMode == .one { seek(to: 0); player.play(); return }
        next()
    }

    private func reshuffle() {
        guard !queue.isEmpty, order.indices.contains(index) else { return }
        let playing = order[index]
        if shuffle {
            order = [playing] + queue.indices.filter { $0 != playing }.shuffled()
            index = 0
        } else {
            order = Array(queue.indices)
            index = playing
        }
    }

    private func tick(_ time: CMTime) {
        let s = time.seconds
        if s.isFinite { position = s }
        if let item = player.currentItem {
            isBuffering = item.status == .readyToPlay && player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        }
    }

    /// Remembers what was played and, for a Spotify song, the YouTube match it found.
    private func recordPlay(_ item: QueueItem, source: StreamSource) {
        let context = Storage.container.mainContext
        let key = item.key
        guard let track = try? context.fetch(FetchDescriptor<Track>(predicate: #Predicate { $0.key == key })).first else { return }
        track.playCount += 1
        track.lastPlayed = Date()
        if track.youtubeId == nil, let v = source.resolvedVideoId { track.youtubeId = v }
        if track.artURL == nil, let c = source.coverURL { track.artURL = c }
        try? context.save()
    }

    // MARK: System integration

    private func configureSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        try? session.setActive(true)
    }

    private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began { isPlaying = false; updateNowPlaying() }
        else if let opts = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
                AVAudioSession.InterruptionOptions(rawValue: opts).contains(.shouldResume) { resume() }
    }

    private func configureRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.resume() }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.pause() }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.togglePlay() }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.next() }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.previous() }; return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            MainActor.assumeIsolated { self?.seek(to: e.positionTime) }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let item = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: item.artist,
            MPMediaItemPropertyAlbumTitle: item.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if let art = item.artURL, let cached = artworkCache[art] {
            info[MPMediaItemPropertyArtwork] = cached
        } else if let art = item.artURL, let url = URL(string: art) {
            Task { [weak self] in
                guard let data = try? await HTTP.getOK(url), let image = UIImage(data: data) else { return }
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self?.artworkCache[art] = artwork
                self?.updateNowPlaying()
            }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }
}
