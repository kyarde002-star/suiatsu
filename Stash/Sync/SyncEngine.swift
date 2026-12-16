import Foundation
import SwiftData

/// Mirrors the listener's Spotify and YouTube Music libraries into the on-device library,
/// like the Android `PlaylistFetchWorker` / `TrackDownloadWorker` pair:
/// 1. `refreshInventory()` lists what exists (playlists, mixes, liked songs);
/// 2. `syncNow()` reads the songs of the ones picked on the Sync tab and queues downloads.
@MainActor
final class SyncEngine: ObservableObject {
    static let shared = SyncEngine()

    @Published private(set) var isRunning = false
    @Published private(set) var status: String = ""
    @Published private(set) var progress: Double = 0
    @Published private(set) var lastError: String?

    private var context: ModelContext { Storage.container.mainContext }

    static func likedKey(_ s: MusicSource) -> String { s == .spotify ? "spotify:liked" : "yt:liked" }
    static func playlistKey(_ s: MusicSource, _ id: String) -> String { s == .spotify ? "spotify:playlist:\(id)" : "yt:playlist:\(id)" }

    // MARK: Inventory

    func refreshInventory() async {
        lastError = nil
        status = "Looking at your libraries…"
        let spotifyOn = await SpotifyAuth.shared.isConnected
        if spotifyOn {
            upsertPlaylist(RemotePlaylist(id: "liked", name: "Liked Songs", kind: .likedSongs), source: .spotify)
            do {
                for p in try await SpotifyClient.shared.userPlaylists() { upsertPlaylist(p, source: .spotify) }
                for p in (try? await SpotifyClient.shared.homeMixes()) ?? [] { upsertPlaylist(p, source: .spotify) }
            } catch { lastError = "Spotify: \(error.localizedDescription)" }
        }
        if YouTubeAuth.isConnected {
            upsertPlaylist(RemotePlaylist(id: "LM", name: "Liked Music", kind: .likedSongs), source: .youtube)
            do {
                for p in try await YTMusicClient.shared.userPlaylists() { upsertPlaylist(p, source: .youtube) }
                for p in (try? await YTMusicClient.shared.homeMixes()) ?? [] { upsertPlaylist(p, source: .youtube) }
            } catch { lastError = "YouTube Music: \(error.localizedDescription)" }
        }
        try? context.save()
        status = ""
    }

    private func upsertPlaylist(_ p: RemotePlaylist, source: MusicSource) {
        let key = p.kind == .likedSongs ? Self.likedKey(source) : Self.playlistKey(source, p.id)
        if let existing = try? context.fetch(FetchDescriptor<Playlist>(predicate: #Predicate { $0.key == key })).first {
            existing.name = p.name
            if let art = p.artURL { existing.artURL = art }
            if let count = p.trackCount { existing.trackCount = count }
        } else {
            context.insert(Playlist(key: key, name: p.name, source: source, sourceId: p.id,
                                    kind: p.kind, artURL: p.artURL, trackCount: p.trackCount ?? 0))
        }
    }

    // MARK: Sync

    func syncNow() async {
        guard !isRunning else { return }
        isRunning = true
        lastError = nil
        progress = 0
        defer { isRunning = false; status = ""; progress = 1 }

        await refreshInventory()
        let picked = (try? context.fetch(FetchDescriptor<Playlist>(predicate: #Predicate { $0.syncEnabled }))) ?? []
        for (i, playlist) in picked.enumerated() {
            status = "Syncing \(playlist.name)…"
            progress = Double(i) / Double(max(picked.count, 1))
            do {
                let tracks = try await fetchTracks(playlist)
                apply(tracks, to: playlist)
                if playlist.keepOffline {
                    DownloadManager.shared.enqueue(playlist.orderedTracks)
                }
            } catch {
                lastError = "\(playlist.name): \(error.localizedDescription)"
            }
        }
        try? context.save()
        AppSettings.shared.lastSyncAt = Date().timeIntervalSince1970
    }

    /// Reads one playlist now (the playlist page's pull-to-refresh).
    func sync(_ playlist: Playlist) async {
        do {
            apply(try await fetchTracks(playlist), to: playlist)
            try? context.save()
        } catch { lastError = error.localizedDescription }
    }

    private func fetchTracks(_ p: Playlist) async throws -> [RemoteTrack] {
        switch (p.musicSource, p.playlistKind) {
        case (.spotify, .likedSongs): return try await SpotifyClient.shared.likedSongs()
        case (.spotify, _): return try await SpotifyClient.shared.playlistTracks(p.sourceId)
        case (.youtube, .likedSongs): return try await YTMusicClient.shared.likedSongs()
        case (.youtube, _): return try await YTMusicClient.shared.playlistTracks(p.sourceId)
        }
    }

    /// Mirrors [remote] into [playlist]: same songs, same order. An empty answer never
    /// empties a playlist that had songs (a failed read must not wipe the mirror).
    private func apply(_ remote: [RemoteTrack], to playlist: Playlist) {
        if remote.isEmpty, !playlist.entries.isEmpty { return }
        let isLiked = playlist.playlistKind == .likedSongs
        let tracks = remote.map { upsertTrack($0, liked: isLiked) }
        for e in playlist.entries { context.delete(e) }
        playlist.entries = []
        for (i, t) in tracks.enumerated() {
            let entry = PlaylistEntry(position: i, track: t)
            context.insert(entry)
            playlist.entries.append(entry)
        }
        playlist.trackCount = tracks.count
        playlist.lastSynced = Date()
        if playlist.artURL == nil { playlist.artURL = tracks.first?.artURL }
    }

    @discardableResult
    func upsertTrack(_ r: RemoteTrack, liked: Bool = false) -> Track {
        let key = r.libraryKey
        let track: Track
        if let existing = try? context.fetch(FetchDescriptor<Track>(predicate: #Predicate { $0.key == key })).first {
            track = existing
            track.title = r.title
            track.artist = r.artist
            if !r.album.isEmpty { track.album = r.album }
            if r.durationMs > 0 { track.durationMs = r.durationMs }
            if let a = r.artURL { track.artURL = a }
            if let e = r.explicit { track.explicit = e }
            if let v = r.youtubeId { track.youtubeId = v }
        } else {
            track = Track(key: key, title: r.title, artist: r.artist, album: r.album, durationMs: r.durationMs,
                          source: r.source, spotifyUri: r.spotifyUri, youtubeId: r.youtubeId,
                          isrc: r.isrc, explicit: r.explicit, artURL: r.artURL)
            context.insert(track)
        }
        if liked, track.likedAt == nil { track.likedAt = Date() }
        return track
    }

    // MARK: Hearts

    func setLiked(_ track: Track, _ liked: Bool) async {
        track.likedAt = liked ? Date() : nil
        try? context.save()
        do {
            if let uri = track.spotifyUri { try await SpotifyClient.shared.setLiked(uri, liked: liked) }
            else if let v = track.youtubeId { try await InnerTubeClient.shared.setLike(videoId: v, liked: liked) }
        } catch {
            lastError = "Couldn't update the like: \(error.localizedDescription)"
        }
    }
}
