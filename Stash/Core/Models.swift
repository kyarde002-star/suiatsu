import Foundation
import SwiftData

enum MusicSource: String, Codable, CaseIterable {
    case spotify = "SPOTIFY"
    case youtube = "YOUTUBE"

    var label: String { self == .spotify ? "Spotify" : "YouTube Music" }
}

enum PlaylistKind: String, Codable {
    case likedSongs = "LIKED_SONGS"
    case dailyMix = "DAILY_MIX"
    case custom = "CUSTOM"
}

/// One song in the library. Same identity rules as the Android `TrackEntity`: a Spotify
/// row is keyed by its track URI, a YouTube row by its video id.
@Model
final class Track {
    @Attribute(.unique) var key: String
    var title: String
    var artist: String
    var album: String
    var durationMs: Int
    var source: String
    var spotifyUri: String?
    var youtubeId: String?
    var isrc: String?
    var explicit: Bool?
    var artURL: String?
    var dateAdded: Date
    var likedAt: Date?
    var lastPlayed: Date?
    var playCount: Int

    /// Offline copy, relative to the app's Documents/Music folder (absolute paths change across installs).
    var localFile: String?
    var fileFormat: String?
    var bitsPerSample: Int?
    var sampleRateHz: Int?
    /// Where the audio came from ("qobuz", "youtube").
    var streamOrigin: String?

    init(key: String, title: String, artist: String, album: String = "", durationMs: Int = 0,
         source: MusicSource, spotifyUri: String? = nil, youtubeId: String? = nil,
         isrc: String? = nil, explicit: Bool? = nil, artURL: String? = nil) {
        self.key = key
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = durationMs
        self.source = source.rawValue
        self.spotifyUri = spotifyUri
        self.youtubeId = youtubeId
        self.isrc = isrc
        self.explicit = explicit
        self.artURL = artURL
        self.dateAdded = Date()
        self.playCount = 0
    }

    var musicSource: MusicSource { MusicSource(rawValue: source) ?? .spotify }
    var isDownloaded: Bool { localFileURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
    var localFileURL: URL? { localFile.map { Storage.musicFolder.appendingPathComponent($0) } }

    var qualityLabel: String? {
        guard let format = fileFormat?.uppercased() else { return nil }
        if let bits = bitsPerSample, let rate = sampleRateHz {
            return "\(format) \(bits)-bit/\(String(format: "%g", Double(rate) / 1000)) kHz"
        }
        return format
    }
}

@Model
final class Playlist {
    @Attribute(.unique) var key: String
    var name: String
    var source: String
    var sourceId: String
    var kind: String
    var artURL: String?
    var trackCount: Int
    var lastSynced: Date?
    /// Picked on the Sync tab: only these are mirrored (liked songs default on).
    var syncEnabled: Bool
    /// Download every song for offline play when synced.
    var keepOffline: Bool
    var pinned: Bool
    var dateAdded: Date
    /// Spotify's revisionId: unchanged means the walk can be skipped.
    var revision: String?

    @Relationship(deleteRule: .cascade, inverse: \PlaylistEntry.playlist)
    var entries: [PlaylistEntry] = []

    init(key: String, name: String, source: MusicSource, sourceId: String, kind: PlaylistKind,
         artURL: String? = nil, trackCount: Int = 0) {
        self.key = key
        self.name = name
        self.source = source.rawValue
        self.sourceId = sourceId
        self.kind = kind.rawValue
        self.artURL = artURL
        self.trackCount = trackCount
        self.syncEnabled = kind == .likedSongs
        self.keepOffline = false
        self.pinned = false
        self.dateAdded = Date()
    }

    var musicSource: MusicSource { MusicSource(rawValue: source) ?? .spotify }
    var playlistKind: PlaylistKind { PlaylistKind(rawValue: kind) ?? .custom }
    var orderedTracks: [Track] { entries.sorted { $0.position < $1.position }.compactMap(\.track) }
}

/// Ordered membership: a song can sit in many playlists.
@Model
final class PlaylistEntry {
    var position: Int
    var playlist: Playlist?
    var track: Track?

    init(position: Int, track: Track) {
        self.position = position
        self.track = track
    }
}

enum Storage {
    static var musicFolder: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Music", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static let container: ModelContainer = {
        do {
            return try ModelContainer(for: Track.self, Playlist.self, PlaylistEntry.self)
        } catch {
            fatalError("Could not open the library database: \(error)")
        }
    }()
}

/// A song from a search or a remote page, not (yet) in the library.
struct RemoteTrack: Identifiable, Hashable, Sendable {
    var id: String { youtubeId ?? spotifyUri ?? "\(artist)-\(title)" }
    var title: String
    var artist: String
    var album: String = ""
    var durationMs: Int = 0
    var youtubeId: String? = nil
    var spotifyUri: String? = nil
    var isrc: String? = nil
    var explicit: Bool? = nil
    var artURL: String? = nil

    var source: MusicSource { spotifyUri != nil ? .spotify : .youtube }
    var libraryKey: String { spotifyUri ?? youtubeId.map { "yt:\($0)" } ?? "\(artist.lowercased())|\(title.lowercased())" }
}

struct RemotePlaylist: Hashable, Sendable {
    var id: String
    var name: String
    var artURL: String?
    var trackCount: Int?
    var kind: PlaylistKind
    var revision: String? = nil
}
