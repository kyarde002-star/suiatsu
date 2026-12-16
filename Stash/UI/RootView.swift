import SwiftUI

struct RootView: View {
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var settings: AppSettings
    @State private var showNowPlaying = false

    var body: some View {
        TabView {
            NavigationStack { HomeView() }
                .tabItem { Label("Home", systemImage: "house.fill") }
            NavigationStack { LibraryView() }
                .tabItem { Label("Library", systemImage: "square.stack.fill") }
            NavigationStack { SearchView() }
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
            NavigationStack { SyncView() }
                .tabItem { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
            NavigationStack { SettingsView() }
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
        }
        .overlay(alignment: .bottom) {
            if player.current != nil {
                MiniPlayer()
                    .onTapGesture { showNowPlaying = true }
                    .padding(.bottom, 54)   // sits just above the tab bar
            }
        }
        .sheet(isPresented: $showNowPlaying) {
            NowPlayingView()
        }
        .background(Theme.background(settings).ignoresSafeArea())
    }
}

struct MiniPlayer: View {
    @EnvironmentObject private var player: PlayerEngine

    var body: some View {
        if let item = player.current {
            HStack(spacing: 12) {
                Artwork(url: item.artURL, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(item.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if player.isBuffering { ProgressView().controlSize(.small) }
                Button { player.togglePlay() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title3)
                }
                Button { player.next() } label: { Image(systemName: "forward.fill").font(.title3) }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay(alignment: .bottom) {
                GeometryReader { geo in
                    Capsule().fill(Theme.accent)
                        .frame(width: player.duration > 0 ? geo.size.width * player.position / player.duration : 0, height: 2)
                }
                .frame(height: 2)
                .padding(.horizontal, 14)
            }
            .padding(.horizontal, 8)
        }
    }
}
