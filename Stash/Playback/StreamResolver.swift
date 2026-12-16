import Foundation

/// A snapshot of a library song that can cross actors (SwiftData models can't).
struct QueueItem: Identifiable, Hashable, Sendable {
    let id = UUID()
    var key: String
    var title: String
    var artist: String
    var album: String
    var durationMs: Int
    var youtubeId: String?
    var spotifyUri: String?
    var isrc: String?
    var explicit: Bool?
    var artURL: String?
    var localFile: URL?

    init(_ t: Track) {
        key = t.key; title = t.title; artist = t.artist; album = t.album
        durationMs = t.durationMs; youtubeId = t.youtubeId; spotifyUri = t.spotifyUri
        isrc = t.isrc; explicit = t.explicit; artURL = t.artURL
        localFile = t.isDownloaded ? t.localFileURL : nil
    }

    init(_ r: RemoteTrack) {
        key = r.libraryKey; title = r.title; artist = r.artist; album = r.album
        durationMs = r.durationMs; youtubeId = r.youtubeId; spotifyUri = r.spotifyUri
        isrc = r.isrc; explicit = r.explicit; artURL = r.artURL; localFile = nil
    }
}

struct StreamSource: Sendable {
    enum Origin: String, Sendable { case local, qobuz, youtube }
    var url: URL
    var headers: [String: String] = [:]
    var origin: Origin
    var format: String            // "flac", "aac", "hls"
    var bitsPerSample: Int? = nil
    var sampleRateHz: Int? = nil
    /// The YouTube video id found by search, so the library can remember it.
    var resolvedVideoId: String? = nil
    var coverURL: String? = nil

    var label: String {
        switch origin {
        case .local: return "On this device"
        case .qobuz:
            if let b = bitsPerSample, let r = sampleRateHz { return "FLAC \(b)-bit/\(String(format: "%g", Double(r) / 1000)) kHz · Qobuz" }
            return "FLAC · Qobuz"
        case .youtube: return "AAC · YouTube Music"
        }
    }
}

enum ResolveError: Error, LocalizedError {
    case notFound
    var errorDescription: String? { "Couldn't find a playable copy of this song." }
}

/// Picks where a song plays from, in the Android app's order minus the shared relay:
/// the downloaded file, then your own Qobuz account (when lossless is on), then YouTube Music.
actor StreamResolver {
    static let shared = StreamResolver()

    private var qobuzIds: [String: Int] = [:]
    private var videoIds: [String: String] = [:]

    func resolve(_ item: QueueItem, preferLossless: Bool) async throws -> StreamSource {
        if let local = item.localFile, FileManager.default.fileExists(atPath: local.path) {
            return StreamSource(url: local, origin: .local, format: local.pathExtension)
        }
        if preferLossless, let q = try? await qobuz(item) { return q }
        if let y = try await youtube(item) { return y }
        throw ResolveError.notFound
    }

    func qobuz(_ item: QueueItem) async throws -> StreamSource? {
        let client = QobuzClient.shared
        guard await client.isConnected else { return nil }
        var id = qobuzIds[item.key]
        var cover: String?
        if id == nil, let c = await client.match(title: item.title, artist: item.artist, durationMs: item.durationMs, isrc: item.isrc) {
            id = c.id
            cover = c.cover
            qobuzIds[item.key] = c.id
        }
        guard let id, let file = try await client.fileURL(trackId: id) else { return nil }
        return StreamSource(url: file.url, origin: .qobuz, format: "flac",
                            bitsPerSample: file.bitDepth, sampleRateHz: file.sampleRateHz, coverURL: cover)
    }

    func videoId(for item: QueueItem) async -> String? {
        if let v = item.youtubeId, v.count == 11 { return v }
        if let v = videoIds[item.key] { return v }
        let found = await YTMusicClient.shared.findVideoId(artist: item.artist, title: item.title,
                                                           durationMs: item.durationMs, explicit: item.explicit)
        if let found { videoIds[item.key] = found }
        return found
    }

    /// Asks YouTube's keyless app clients for audio iOS can decode (AAC in MP4, or HLS).
    /// Opus/WebM is skipped: AVPlayer can't play it. Each candidate URL is tail-probed,
    /// because a gated URL serves the first ~1 MB and then 403s.
    func youtube(_ item: QueueItem, forDownload: Bool = false) async throws -> StreamSource? {
        guard let videoId = await videoId(for: item) else { return nil }
        for variant in [InnerTubeVariant.ios, .androidVR, .visionOS] {
            guard let json = try? await InnerTubeClient.shared.player(videoId: videoId, variant: variant),
                  json.pathStr("playabilityStatus", "status") == "OK",
                  let streaming = json.obj("streamingData") else { continue }
            let headers = ["User-Agent": variant.userAgent]
            let formats = (streaming.arr("adaptiveFormats") ?? []).objects
                .filter { ($0.str("mimeType") ?? "").hasPrefix("audio/mp4") && $0.str("url") != nil }
                .sorted { ($0.int("bitrate") ?? 0) > ($1.int("bitrate") ?? 0) }
            for f in formats {
                guard let s = f.str("url"), let url = URL(string: s) else { continue }
                if await Self.tailProbe(url, contentLength: f.int("contentLength") ?? Int(f.str("contentLength") ?? ""), headers: headers) {
                    return StreamSource(url: url, headers: headers, origin: .youtube, format: "aac",
                                        resolvedVideoId: videoId, coverURL: ArtURL.youTubeThumbnail(videoId))
                }
            }
            if !forDownload, let hls = streaming.str("hlsManifestUrl"), let url = URL(string: hls) {
                return StreamSource(url: url, headers: headers, origin: .youtube, format: "hls",
                                    resolvedVideoId: videoId, coverURL: ArtURL.youTubeThumbnail(videoId))
            }
        }
        return nil
    }

    static func tailProbe(_ url: URL, contentLength: Int?, headers: [String: String]) async -> Bool {
        var req = URLRequest(url: url)
        headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }
        if let len = contentLength, len > 2 {
            req.setValue("bytes=\(len - 2)-\(len - 1)", forHTTPHeaderField: "Range")
        } else {
            req.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        }
        req.timeoutInterval = 8
        guard let reply = try? await HTTP.send(req) else { return false }
        return reply.1.statusCode == 206 || reply.1.statusCode == 200
    }
}
