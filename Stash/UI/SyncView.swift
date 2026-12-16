import SwiftUI
import SwiftData

/// The Sync tab: pick which playlists and mixes to mirror, and whether to download them.
struct SyncView: View {
    @Query(sort: \Playlist.name) private var playlists: [Playlist]
    @EnvironmentObject private var sync: SyncEngine
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var settings: AppSettings
    @State private var spotifyConnected = false

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    if sync.isRunning {
                        ProgressView(value: sync.progress)
                        Text(sync.status).font(.caption).foregroundStyle(.secondary)
                    } else if settings.lastSyncAt > 0 {
                        Text("Last synced \(Date(timeIntervalSince1970: settings.lastSyncAt).formatted(.relative(presentation: .named)))")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let e = sync.lastError { Text(e).font(.caption).foregroundStyle(.orange) }
                    if downloads.pendingCount > 0 {
                        HStack {
                            Text("\(downloads.pendingCount) downloads left").font(.caption)
                            Spacer()
                            Button("Stop") { downloads.cancelAll() }.font(.caption)
                        }
                    }
                    Button {
                        Task { await sync.syncNow() }
                    } label: {
                        Label(sync.isRunning ? "Syncing…" : "Sync now", systemImage: "arrow.triangle.2.circlepath")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(sync.isRunning || (!spotifyConnected && !YouTubeAuth.isConnected))
                }
                Toggle("Auto-sync when I open Stash", isOn: $settings.autoSync)
            }

            if !spotifyConnected && !YouTubeAuth.isConnected {
                EmptyState(icon: "person.crop.circle.badge.plus", title: "Connect an account",
                           message: "Sign in to Spotify or YouTube Music under Settings › Accounts.")
            }

            ForEach(MusicSource.allCases, id: \.self) { source in
                let mine = playlists.filter { $0.musicSource == source }
                if !mine.isEmpty {
                    group("\(source.label) · Liked", mine.filter { $0.playlistKind == .likedSongs })
                    group("\(source.label) · Mixes", mine.filter { $0.playlistKind == .dailyMix })
                    group("\(source.label) · Playlists", mine.filter { $0.playlistKind == .custom })
                }
            }
            Color.clear.frame(height: 70).listRowSeparator(.hidden)
        }
        .navigationTitle("Sync")
        .refreshable { await sync.refreshInventory() }
        .task {
            spotifyConnected = await SpotifyAuth.shared.isConnected
            if playlists.isEmpty { await sync.refreshInventory() }
        }
    }

    @ViewBuilder
    private func group(_ title: String, _ items: [Playlist]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { p in SyncRow(playlist: p) }
            }
        }
    }
}

private struct SyncRow: View {
    @Bindable var playlist: Playlist

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: playlist.artURL, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name).lineLimit(1)
                Text(playlist.lastSynced.map { "\(playlist.trackCount) songs · synced \($0.formatted(.relative(presentation: .named)))" }
                     ?? "\(playlist.trackCount) songs")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if playlist.syncEnabled {
                Button { playlist.keepOffline.toggle() } label: {
                    Image(systemName: playlist.keepOffline ? "arrow.down.circle.fill" : "arrow.down.circle")
                        .foregroundStyle(playlist.keepOffline ? Theme.accent : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playlist.keepOffline ? "Downloading" : "Stream only")
            }
            Toggle("", isOn: $playlist.syncEnabled).labelsHidden().tint(Theme.accent)
        }
    }
}
