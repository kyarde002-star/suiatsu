import Foundation
import SwiftData
import Network
import UIKit

/// Saves songs for offline play, from the listener's own sources only:
/// FLAC from their Qobuz account when lossless is on and Qobuz has the song,
/// otherwise AAC (M4A) from YouTube Music.
@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    enum State: Equatable { case queued, downloading(Double), failed(String) }

    @Published private(set) var states: [String: State] = [:]
    @Published private(set) var queue: [String] = []

    private var active = 0
    private let maxConcurrent = 2
    private let monitor = NWPathMonitor()
    private(set) var isOnCellular = false
    private var bgTask: UIBackgroundTaskIdentifier = .invalid

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let cellular = path.usesInterfaceType(.cellular)
            Task { @MainActor in self?.isOnCellular = cellular; self?.pump() }
        }
        monitor.start(queue: DispatchQueue(label: "stash.network"))
    }

    var pendingCount: Int { queue.count + active }

    func enqueue(_ tracks: [Track]) {
        for t in tracks where !t.isDownloaded && states[t.key] == nil {
            states[t.key] = .queued
            queue.append(t.key)
        }
        pump()
    }

    func cancelAll() {
        for k in queue { states[k] = nil }
        queue.removeAll()
    }

    func delete(_ track: Track) {
        if let url = track.localFileURL { try? FileManager.default.removeItem(at: url) }
        track.localFile = nil
        track.fileFormat = nil
        track.bitsPerSample = nil
        track.sampleRateHz = nil
        states[track.key] = nil
        try? Storage.container.mainContext.save()
    }

    private func pump() {
        if isOnCellular, !AppSettings.shared.downloadOnCellular { return }
        while active < maxConcurrent, !queue.isEmpty {
            let key = queue.removeFirst()
            active += 1
            beginBackgroundTime()
            Task { await self.download(key); self.active -= 1; self.pump(); self.endBackgroundTimeIfIdle() }
        }
    }

    private func download(_ key: String) async {
        let context = Storage.container.mainContext
        guard let track = try? context.fetch(FetchDescriptor<Track>(predicate: #Predicate { $0.key == key })).first else { return }
        let item = QueueItem(track)
        states[key] = .downloading(0)
        do {
            let resolver = StreamResolver.shared
            var source: StreamSource?
            if AppSettings.shared.downloadQuality == .lossless { source = try? await resolver.qobuz(item) }
            if source == nil, AppSettings.shared.downloadQuality == .aac || AppSettings.shared.lossyFallback {
                source = try await resolver.youtube(item, forDownload: true)
            }
            guard let source else { throw ResolveError.notFound }

            let ext = source.format == "flac" ? "flac" : "m4a"
            let name = Self.fileName(for: track, ext: ext)
            let dest = Storage.musicFolder.appendingPathComponent(name)
            try await fetch(source, to: dest) { [weak self] p in self?.states[key] = .downloading(p) }

            track.localFile = name
            track.fileFormat = source.format == "flac" ? "flac" : "aac"
            track.bitsPerSample = source.bitsPerSample
            track.sampleRateHz = source.sampleRateHz
            track.streamOrigin = source.origin.rawValue
            if track.youtubeId == nil { track.youtubeId = source.resolvedVideoId }
            try? context.save()
            states[key] = nil
        } catch {
            states[key] = .failed(error.localizedDescription)
        }
    }

    /// googlevideo throttles one long request, so YouTube audio comes down in 10 MB ranges;
    /// a Qobuz FLAC link is one plain download.
    private func fetch(_ source: StreamSource, to dest: URL, progress: @escaping (Double) -> Void) async throws {
        let tmp = dest.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: tmp)
        FileManager.default.createFile(atPath: tmp.path, contents: nil)
        let handle = try FileHandle(forWritingTo: tmp)
        defer { try? handle.close() }

        if source.origin == .youtube {
            let total = URLComponents(url: source.url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "clen" }?.value.flatMap { Int($0) }
            let chunk = 10 * 1024 * 1024
            var start = 0
            while true {
                let end = total.map { min(start + chunk, $0) - 1 } ?? (start + chunk - 1)
                var req = URLRequest(url: source.url.appending(query: ["range": "\(start)-\(end)"]))
                source.headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }
                let (data, resp) = try await HTTP.send(req)
                guard (200..<300).contains(resp.statusCode) else { throw HTTPError.status(resp.statusCode, "") }
                try handle.write(contentsOf: data)
                start += data.count
                if let total { progress(Double(start) / Double(total)) }
                if data.isEmpty { break }
                if let total {
                    if start >= total { break }
                } else if data.count < chunk {
                    break
                }
            }
        } else {
            var req = URLRequest(url: source.url)
            source.headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }
            progress(0.05)
            let (file, resp) = try await HTTP.session.download(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw HTTPError.badResponse }
            try? handle.close()
            try? FileManager.default.removeItem(at: tmp)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: file, to: dest)
            progress(1)
            return
        }
        try handle.close()
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
    }

    static func fileName(for t: Track, ext: String) -> String {
        let raw = "\(t.artist) - \(t.title)"
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " ._-"))
        let safe = String(raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }).prefix(80)
        let suffix = Hash.md5(t.key).prefix(8)
        return "\(safe) [\(suffix)].\(ext)"
    }

    private func beginBackgroundTime() {
        guard bgTask == .invalid else { return }
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "downloads") { [weak self] in
            Task { @MainActor in self?.endBackgroundTime() }
        }
    }

    private func endBackgroundTimeIfIdle() { if active == 0 && queue.isEmpty { endBackgroundTime() } }

    private func endBackgroundTime() {
        guard bgTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(bgTask)
        bgTask = .invalid
    }
}
