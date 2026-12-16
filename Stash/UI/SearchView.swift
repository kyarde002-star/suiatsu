import SwiftUI
import SwiftData

struct SearchView: View {
    @State private var query = ""
    @State private var results: [RemoteTrack] = []
    @State private var loading = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @Query(sort: \Track.title) private var library: [Track]
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var sync: SyncEngine
    @EnvironmentObject private var downloads: DownloadManager

    private var libraryHits: [Track] {
        guard query.count >= 2 else { return [] }
        return library.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.artist.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            if !libraryHits.isEmpty {
                Section("In your library") {
                    ForEach(libraryHits.prefix(8)) { t in
                        TrackRow(track: t).onTapGesture { player.play([QueueItem(t)], context: "Search") }
                    }
                }
            }
            Section(query.isEmpty ? "" : "YouTube Music") {
                if loading { HStack { Spacer(); ProgressView(); Spacer() } }
                if let error { Text(error).foregroundStyle(.secondary) }
                ForEach(results) { r in
                    HStack(spacing: 12) {
                        Artwork(url: r.artURL, size: 46)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.title).lineLimit(1)
                            Text([r.artist, r.album].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Text((Double(r.durationMs) / 1000).clock).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        let idx = results.firstIndex(of: r) ?? 0
                        player.play(results.map(QueueItem.init), startAt: idx, context: "Search: \(query)")
                    }
                    .contextMenu {
                        Button { player.playNext(QueueItem(r)) } label: { Label("Play next", systemImage: "text.insert") }
                        Button { player.addToQueue(QueueItem(r)) } label: { Label("Add to queue", systemImage: "text.append") }
                        Button {
                            let t = sync.upsertTrack(r)
                            Task { await sync.setLiked(t, true) }
                        } label: { Label("Like", systemImage: "heart") }
                        Button {
                            let t = sync.upsertTrack(r)
                            downloads.enqueue([t])
                        } label: { Label("Download", systemImage: "arrow.down.circle") }
                    }
                }
            }
            Color.clear.frame(height: 70).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .navigationTitle("Search")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Songs, artists, albums")
        .onChange(of: query) { _, q in schedule(q) }
        .onSubmit(of: .search) { schedule(query, delay: 0) }
    }

    @MainActor private func schedule(_ q: String, delay: UInt64 = 400_000_000) {
        task?.cancel()
        let trimmed = q.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { results = []; error = nil; return }
        task = Task {
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            loading = true
            defer { loading = false }
            do {
                let found = try await YTMusicClient.shared.searchSongs(trimmed)
                guard !Task.isCancelled else { return }
                results = found
                error = found.isEmpty ? "No songs found." : nil
            } catch {
                guard !Task.isCancelled else { return }
                self.error = "Search isn't answering right now."
            }
        }
    }
}
