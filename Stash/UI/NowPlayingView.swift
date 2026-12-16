import SwiftUI
import SwiftData

struct NowPlayingView: View {
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var sync: SyncEngine
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var pane: Pane = .art
    @State private var scrubbing: Double?
    @State private var lyrics: Lyrics?
    @State private var lyricsLoading = false

    enum Pane { case art, lyrics, queue }

    private var libraryTrack: Track? {
        guard let key = player.current?.key else { return nil }
        return try? context.fetch(FetchDescriptor<Track>(predicate: #Predicate { $0.key == key })).first
    }

    var body: some View {
        if let item = player.current {
            VStack(spacing: 18) {
                Capsule().fill(.secondary.opacity(0.4)).frame(width: 40, height: 5).padding(.top, 8)
                Text(player.contextName.isEmpty ? "Now playing" : player.contextName)
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)

                Group {
                    switch pane {
                    case .art: Artwork(url: item.artURL, size: 320, corner: 16).shadow(radius: 20, y: 10)
                    case .lyrics: LyricsPane(lyrics: lyrics, loading: lyricsLoading)
                    case .queue: QueuePane()
                    }
                }
                .frame(maxHeight: .infinity)

                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.title3.bold()).lineLimit(1)
                        Text(item.artist).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    if let t = libraryTrack {
                        Button { Task { await sync.setLiked(t, t.likedAt == nil) } } label: {
                            Image(systemName: t.likedAt != nil ? "heart.fill" : "heart").font(.title2)
                                .foregroundStyle(t.likedAt != nil ? Theme.accent : .primary)
                        }
                    }
                }

                VStack(spacing: 4) {
                    Slider(value: Binding(get: { scrubbing ?? player.position },
                                          set: { scrubbing = $0 }),
                           in: 0...max(player.duration, 1),
                           onEditingChanged: { editing in
                               if !editing, let s = scrubbing { player.seek(to: s); scrubbing = nil }
                           })
                    HStack {
                        Text((scrubbing ?? player.position).clock)
                        Spacer()
                        if let label = player.sourceLabel { Text(label).font(.caption2.weight(.semibold)).foregroundStyle(Theme.accent) }
                        Spacer()
                        Text(player.duration.clock)
                    }
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }

                if let e = player.errorMessage { Text(e).font(.caption).foregroundStyle(.orange).lineLimit(2) }

                HStack {
                    Button { player.shuffle.toggle() } label: {
                        Image(systemName: "shuffle").foregroundStyle(player.shuffle ? Theme.accent : .secondary)
                    }
                    Spacer()
                    Button { player.previous() } label: { Image(systemName: "backward.fill").font(.title) }
                    Spacer()
                    Button { player.togglePlay() } label: {
                        ZStack {
                            Circle().fill(Theme.accent).frame(width: 72, height: 72)
                            if player.isBuffering && !player.isPlaying {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title).foregroundStyle(.white)
                            }
                        }
                    }
                    Spacer()
                    Button { player.next() } label: { Image(systemName: "forward.fill").font(.title) }
                    Spacer()
                    Button { player.cycleRepeat() } label: {
                        Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                            .foregroundStyle(player.repeatMode == .off ? .secondary : Theme.accent)
                    }
                }
                .buttonStyle(.plain)

                HStack {
                    paneButton(.lyrics, "quote.bubble")
                    Spacer()
                    paneButton(.queue, "list.bullet")
                }
                .padding(.bottom, 8)
            }
            .padding(.horizontal, 24)
            .task(id: item.key) { await loadLyrics(item) }
            .presentationDragIndicator(.hidden)
        } else {
            EmptyState(icon: "music.note", title: "Nothing playing", message: "Pick a song to start.")
                .onAppear { dismiss() }
        }
    }

    private func paneButton(_ target: Pane, _ icon: String) -> some View {
        Button { withAnimation { pane = pane == target ? .art : target } } label: {
            Image(systemName: icon).font(.title3).foregroundStyle(pane == target ? Theme.accent : .secondary)
        }
        .buttonStyle(.plain)
    }

    @MainActor private func loadLyrics(_ item: QueueItem) async {
        lyrics = nil
        guard AppSettings.shared.showLyrics else { return }
        lyricsLoading = true
        lyrics = await LyricsService.shared.lyrics(for: item)
        lyricsLoading = false
    }
}

private struct LyricsPane: View {
    let lyrics: Lyrics?
    let loading: Bool
    @EnvironmentObject private var player: PlayerEngine

    var body: some View {
        if loading {
            ProgressView()
        } else if let lyrics, !lyrics.synced.isEmpty {
            let active = lyrics.activeIndex(at: player.position)
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(Array(lyrics.synced.enumerated()), id: \.offset) { i, line in
                            Text(line.text.isEmpty ? "♪" : line.text)
                                .font(.title2.bold())
                                .foregroundStyle(i == active ? Color.primary : Color.secondary.opacity(0.6))
                                .scaleEffect(i == active ? 1.02 : 1, anchor: .leading)
                                .id(i)
                                .onTapGesture { player.seek(to: line.time) }
                        }
                    }
                    .padding(.vertical, 120)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: active) { _, idx in
                    guard let idx else { return }
                    withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(idx, anchor: .center) }
                }
            }
        } else if let plain = lyrics?.plain, !plain.isEmpty {
            ScrollView { Text(plain).font(.title3).frame(maxWidth: .infinity, alignment: .leading) }
        } else if lyrics?.instrumental == true {
            EmptyState(icon: "pianokeys", title: "Instrumental", message: "")
        } else {
            EmptyState(icon: "quote.bubble", title: "No lyrics", message: "LRCLIB doesn't have this one yet.")
        }
    }
}

private struct QueuePane: View {
    @EnvironmentObject private var player: PlayerEngine

    var body: some View {
        let next = player.upNext
        if next.isEmpty {
            EmptyState(icon: "list.bullet", title: "Queue is empty", message: "")
        } else {
            List {
                Section("Up next") {
                    ForEach(Array(next.enumerated()), id: \.element.id) { i, item in
                        HStack(spacing: 12) {
                            Artwork(url: item.artURL, size: 40)
                            VStack(alignment: .leading) {
                                Text(item.title).lineLimit(1)
                                Text(item.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { player.jump(toUpNext: i) }
                    }
                }
            }
            .listStyle(.plain)
        }
    }
}
