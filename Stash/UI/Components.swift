import SwiftUI
import SwiftData

struct Artwork: View {
    var url: String?
    var size: CGFloat
    var corner: CGFloat = 6

    var body: some View {
        AsyncImage(url: url.flatMap(URL.init(string:))) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [Theme.accent.opacity(0.6), Theme.accent.opacity(0.2)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").foregroundStyle(.white.opacity(0.8))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner))
    }
}

struct TrackRow: View {
    let track: Track
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var player: PlayerEngine

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: track.artURL, size: 46)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(track.title)
                        .font(.body.weight(player.current?.key == track.key ? .semibold : .regular))
                        .foregroundStyle(player.current?.key == track.key ? Theme.accent : .primary)
                        .lineLimit(1)
                    if track.explicit == true {
                        Image(systemName: "e.square.fill").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 4) {
                    Image(systemName: track.musicSource == .spotify ? "s.circle.fill" : "play.circle.fill")
                        .font(.caption2).foregroundStyle(track.musicSource == .spotify ? .green : .red)
                    Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            downloadBadge
        }
        .contentShape(Rectangle())
        .contextMenu { TrackMenu(track: track) }
    }

    @ViewBuilder private var downloadBadge: some View {
        if track.isDownloaded {
            VStack(alignment: .trailing, spacing: 1) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(Theme.accent)
                if track.fileFormat == "flac" { Text("FLAC").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary) }
            }
        } else {
            switch downloads.states[track.key] {
            case .downloading(let p): ProgressView(value: p).progressViewStyle(.circular).controlSize(.small)
            case .queued: Image(systemName: "clock").foregroundStyle(.secondary)
            case .failed: Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
            case nil: EmptyView()
            }
        }
    }
}

struct TrackMenu: View {
    let track: Track
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var sync: SyncEngine

    var body: some View {
        Button { player.playNext(QueueItem(track)) } label: { Label("Play next", systemImage: "text.insert") }
        Button { player.addToQueue(QueueItem(track)) } label: { Label("Add to queue", systemImage: "text.append") }
        Button {
            Task { await sync.setLiked(track, track.likedAt == nil) }
        } label: {
            Label(track.likedAt == nil ? "Like" : "Unlike", systemImage: track.likedAt == nil ? "heart" : "heart.slash")
        }
        if track.isDownloaded {
            Button(role: .destructive) { downloads.delete(track) } label: { Label("Remove download", systemImage: "trash") }
        } else {
            Button { downloads.enqueue([track]) } label: { Label("Download", systemImage: "arrow.down.circle") }
        }
    }
}

struct EmptyState: View {
    var icon: String
    var title: String
    var message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 40)).foregroundStyle(Theme.accent)
            Text(title).font(.headline)
            Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

extension Double {
    var clock: String {
        guard isFinite, self >= 0 else { return "0:00" }
        let s = Int(self)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}
