import Foundation
import SwiftUI

enum AppTheme: String, CaseIterable, Identifiable {
    case system, dark, light, black
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return "System"
        case .dark: return "Dark"
        case .light: return "Light"
        case .black: return "Pure black"
        }
    }
}

enum DownloadQuality: String, CaseIterable, Identifiable {
    /// FLAC from your own Qobuz account when it has the song, else AAC from YouTube.
    case lossless
    /// AAC from YouTube Music only.
    case aac
    var id: String { rawValue }
    var label: String { self == .lossless ? "Lossless (your Qobuz)" : "AAC" }
}

/// User preferences, mirrored from the Android settings that apply to this port.
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @AppStorage("theme") var theme: AppTheme = .dark
    @AppStorage("downloadQuality") var downloadQuality: DownloadQuality = .lossless
    @AppStorage("streamOnCellular") var streamOnCellular = true
    @AppStorage("downloadOnCellular") var downloadOnCellular = false
    @AppStorage("autoSync") var autoSync = false
    @AppStorage("lossyFallback") var lossyFallback = true
    @AppStorage("showLyrics") var showLyrics = true
    @AppStorage("lastSyncAt") var lastSyncAt: Double = 0

    var colorScheme: ColorScheme? {
        switch theme {
        case .system: return nil
        case .light: return .light
        case .dark, .black: return .dark
        }
    }
}
