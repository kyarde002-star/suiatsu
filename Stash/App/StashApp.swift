import SwiftUI
import SwiftData

@main
@MainActor
struct StashApp: App {
    @StateObject private var settings = AppSettings.shared
    @StateObject private var player = PlayerEngine.shared
    @StateObject private var sync = SyncEngine.shared
    @StateObject private var downloads = DownloadManager.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(player)
                .environmentObject(sync)
                .environmentObject(downloads)
                .preferredColorScheme(settings.colorScheme)
                .tint(Theme.accent)
        }
        .modelContainer(Storage.container)
        .onChange(of: scenePhase) { _, phase in
            // Auto-sync: at most every 6 hours, when the app comes to the foreground.
            guard phase == .active, settings.autoSync,
                  Date().timeIntervalSince1970 - settings.lastSyncAt > 6 * 3600 else { return }
            Task { await sync.syncNow() }
        }
    }
}

enum Theme {
    static let accent = Color(red: 0.545, green: 0.361, blue: 0.965)   // Stash violet #8b5cf6

    @MainActor static func background(_ settings: AppSettings) -> Color {
        settings.theme == .black ? .black : Color(uiColor: .systemBackground)
    }
}
