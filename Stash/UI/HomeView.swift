import SwiftUI
import SwiftData

struct HomeView: View {
    @Query(sort: \Playlist.dateAdded) private var playlists: [Playlist]
    @Query(filter: #Predicate<Track> { $0.lastPlayed != nil }, sort: \Track.lastPlayed, order: .reverse)
    private var recent: [Track]
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var sync: SyncEngine

    private var mixes: [Playlist] { playlists.filter { $0.playlistKind == .dailyMix && !$0.entries.isEmpty } }
    private var pinned: [Playlist] { playlists.filter { ($0.pinned || $0.playlistKind == .likedSongs) && !$0.entries.isEmpty } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if playlists.isEmpty {
                    EmptyState(icon: "music.note.house", title: "Nothing here yet",
                               message: "Connect Spotify or YouTube Music in Settings, then pick what to mirror on the Sync tab.")
                }
                if !pinned.isEmpty { shelf("Your stash", pinned) }
                if !mixes.isEmpty { shelf("Your mixes", mixes) }
                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Recently played").font(.title3.bold()).padding(.horizontal)
                        ForEach(recent.prefix(10)) { t in
                            TrackRow(track: t)
                                .padding(.horizontal)
                                .onTapGesture {
                                    let list = Array(recent.prefix(30))
                                    player.play(list.map(QueueItem.init), startAt: list.firstIndex(of: t) ?? 0, context: "Recently played")
                                }
                        }
                    }
                }
            }
            .padding(.vertical)
            .padding(.bottom, 80)
        }
        .navigationTitle("Stash")
        .refreshable { await sync.syncNow() }
    }

    private func shelf(_ title: String, _ items: [Playlist]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold()).padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(items) { p in
                        NavigationLink { PlaylistDetailView(playlist: p) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Artwork(url: p.artURL, size: 140, corner: 10)
                                Text(p.name).font(.subheadline.weight(.medium)).lineLimit(1)
                                Text("\(p.trackCount) songs · \(p.musicSource.label)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(width: 140)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
        }
    }
}
