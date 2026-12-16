import SwiftUI
import SwiftData

struct LibraryView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case playlists = "Playlists", liked = "Liked", songs = "Songs", downloads = "Downloaded"
        var id: String { rawValue }
    }

    @State private var section: Tab = .playlists
    @State private var filter = ""
    @Query(sort: \Playlist.name) private var playlists: [Playlist]
    @Query(sort: \Track.title) private var tracks: [Track]
    @EnvironmentObject private var player: PlayerEngine

    private var synced: [Playlist] { playlists.filter { !$0.entries.isEmpty } }

    private var shownTracks: [Track] {
        let base: [Track]
        switch section {
        case .liked: base = tracks.filter { $0.likedAt != nil }.sorted { ($0.likedAt ?? .distantPast) > ($1.likedAt ?? .distantPast) }
        case .downloads: base = tracks.filter(\.isDownloaded)
        default: base = tracks
        }
        guard !filter.isEmpty else { return base }
        return base.filter { $0.title.localizedCaseInsensitiveContains(filter) || $0.artist.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        List {
            Picker("Section", selection: $section) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)

            if section == .playlists {
                if synced.isEmpty {
                    EmptyState(icon: "music.note.list", title: "No playlists synced",
                               message: "Pick playlists on the Sync tab and tap Sync now.")
                }
                ForEach(synced.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }) { p in
                    NavigationLink { PlaylistDetailView(playlist: p) } label: {
                        HStack(spacing: 12) {
                            Artwork(url: p.artURL, size: 54, corner: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).lineLimit(1)
                                Text("\(p.trackCount) songs · \(p.musicSource.label)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } else {
                if !shownTracks.isEmpty {
                    Button {
                        player.shuffle = true
                        player.play(shownTracks.map(QueueItem.init), startAt: Int.random(in: 0..<shownTracks.count), context: section.rawValue)
                    } label: { Label("Shuffle \(shownTracks.count) songs", systemImage: "shuffle") }
                }
                ForEach(shownTracks) { t in
                    TrackRow(track: t)
                        .onTapGesture {
                            let list = shownTracks
                            player.play(list.map(QueueItem.init), startAt: list.firstIndex(of: t) ?? 0, context: section.rawValue)
                        }
                }
            }
            Color.clear.frame(height: 70).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .searchable(text: $filter, prompt: "Filter your library")
        .navigationTitle("Library")
    }
}

struct PlaylistDetailView: View {
    @Bindable var playlist: Playlist
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var sync: SyncEngine

    var body: some View {
        let tracks = playlist.orderedTracks
        List {
            VStack(spacing: 12) {
                Artwork(url: playlist.artURL, size: 200, corner: 14)
                Text(playlist.name).font(.title2.bold()).multilineTextAlignment(.center)
                Text("\(tracks.count) songs · \(playlist.musicSource.label)")
                    .font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 14) {
                    Button {
                        player.shuffle = false
                        player.play(tracks.map(QueueItem.init), context: playlist.name)
                    } label: { Label("Play", systemImage: "play.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                    Button {
                        player.shuffle = true
                        player.play(tracks.map(QueueItem.init), startAt: Int.random(in: 0..<max(tracks.count, 1)), context: playlist.name)
                    } label: { Label("Shuffle", systemImage: "shuffle").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                }
                .disabled(tracks.isEmpty)
                Toggle(isOn: Binding(get: { playlist.keepOffline }, set: { on in
                    playlist.keepOffline = on
                    if on { downloads.enqueue(tracks) }
                })) {
                    Label("Download", systemImage: "arrow.down.circle")
                }
                .tint(Theme.accent)
            }
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)

            ForEach(Array(tracks.enumerated()), id: \.element.key) { i, t in
                TrackRow(track: t)
                    .onTapGesture { player.play(tracks.map(QueueItem.init), startAt: i, context: playlist.name) }
            }
            Color.clear.frame(height: 70).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await sync.sync(playlist) }
    }
}
