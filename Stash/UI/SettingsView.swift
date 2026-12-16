import SwiftUI
import SwiftData

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var sync: SyncEngine
    @State private var spotifyUser: String?
    @State private var spotifyConnected = false
    @State private var youtubeConnected = YouTubeAuth.isConnected
    @State private var qobuzConnected = false
    @State private var sheet: SheetKind?
    @State private var message: String?
    @State private var storageUsed: String = ""

    enum SheetKind: Identifiable {
        case spotifyWeb, spotifyPaste, youtubeWeb, youtubePaste, qobuz
        var id: Self { self }
    }

    var body: some View {
        Form {
            Section("Accounts") {
                accountRow("Spotify", icon: "s.circle.fill", color: .green, connected: spotifyConnected,
                           detail: spotifyUser.map { "Signed in as \($0)" },
                           connect: { sheet = .spotifyWeb }, paste: { sheet = .spotifyPaste },
                           disconnect: { Task { await SpotifyAuth.shared.disconnect(); await refresh() } })
                accountRow("YouTube Music", icon: "play.circle.fill", color: .red, connected: youtubeConnected, detail: nil,
                           connect: { sheet = .youtubeWeb }, paste: { sheet = .youtubePaste },
                           disconnect: { YouTubeAuth.disconnect(); Task { await refresh() } })
                if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
            }

            Section {
                Picker("Quality", selection: $settings.downloadQuality) {
                    ForEach(DownloadQuality.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Fall back to AAC when there's no lossless copy", isOn: $settings.lossyFallback)
                HStack {
                    Label("Qobuz", systemImage: "waveform")
                    Spacer()
                    if qobuzConnected {
                        Text("Connected").foregroundStyle(.secondary)
                        Button("Disconnect", role: .destructive) { Task { await QobuzClient.shared.disconnect(); await refresh() } }
                            .buttonStyle(.borderless)
                    } else {
                        Button("Connect") { sheet = .qobuz }.buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("Audio & quality")
            } footer: {
                Text("Lossless uses your own Qobuz subscription. Without one, Stash plays and downloads AAC from YouTube Music.")
            }

            Section("Network") {
                Toggle("Stream on cellular", isOn: $settings.streamOnCellular)
                Toggle("Download on cellular", isOn: $settings.downloadOnCellular)
            }

            Section("Appearance") {
                Picker("Theme", selection: $settings.theme) {
                    ForEach(AppTheme.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Show lyrics", isOn: $settings.showLyrics)
            }

            Section {
                LabeledContent("Downloaded music", value: storageUsed)
                Button("Delete all downloads", role: .destructive) { deleteAllDownloads() }
            } header: { Text("Storage") }

            Section {
                Link("Stash on GitHub", destination: URL(string: "https://github.com/rawnaldclark/Stash")!)
                Text("Stash keeps your logins on this device, in the Keychain. It has no account of its own and sends no analytics.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("About") }

            Color.clear.frame(height: 50).listRowBackground(Color.clear)
        }
        .navigationTitle("Settings")
        .task { await refresh() }
        .sheet(item: $sheet) { kind in
            NavigationStack { sheetContent(kind) }
        }
    }

    @ViewBuilder
    private func sheetContent(_ kind: SheetKind) -> some View {
        switch kind {
        case .spotifyWeb:
            LoginWebView(service: .spotify) { spDc in connectSpotify(spDc) }
                .navigationTitle("Sign in to Spotify").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { sheet = nil } }
                    ToolbarItem(placement: .primaryAction) { Button("Paste cookie") { sheet = .spotifyPaste } }
                }
        case .spotifyPaste:
            PasteCredentialView(title: "Spotify sp_dc cookie",
                                help: "On a computer: open.spotify.com → DevTools (F12) → Application → Cookies → copy the value of sp_dc.") { value in
                connectSpotify(value)
            }
        case .youtubeWeb:
            LoginWebView(service: .youtube) { cookie in connectYouTube(cookie) }
                .navigationTitle("Sign in to YouTube").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { sheet = nil } }
                    ToolbarItem(placement: .primaryAction) { Button("Paste cookie") { sheet = .youtubePaste } }
                }
        case .youtubePaste:
            PasteCredentialView(title: "YouTube Music cookie",
                                help: "On a computer: music.youtube.com → DevTools (F12) → Network → filter \"browse\" → copy the whole cookie: request header.") { value in
                connectYouTube(value)
            }
        case .qobuz:
            QobuzLoginView { ok in
                sheet = nil
                message = ok ? "Qobuz connected." : nil
                Task { await refresh() }
            }
        }
    }

    private func accountRow(_ name: String, icon: String, color: Color, connected: Bool, detail: String?,
                            connect: @escaping () -> Void, paste: @escaping () -> Void, disconnect: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: icon).foregroundStyle(color).font(.title2)
            VStack(alignment: .leading) {
                Text(name)
                Text(detail ?? (connected ? "Connected" : "Not connected")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if connected {
                Button("Disconnect", role: .destructive, action: disconnect).buttonStyle(.borderless)
            } else {
                Menu("Connect") {
                    Button("Sign in", action: connect)
                    Button("Paste cookie", action: paste)
                }
            }
        }
    }

    private func connectSpotify(_ spDc: String) {
        sheet = nil
        Task {
            do {
                let s = try await SpotifyAuth.shared.connect(spDc: spDc)
                message = "Spotify connected\(s.username.isEmpty ? "" : " as \(s.username)")."
                await refresh()
                await sync.refreshInventory()
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func connectYouTube(_ cookie: String) {
        sheet = nil
        guard YouTubeAuth.sapiSid(cookie) != nil else {
            message = "That cookie has no SAPISID. Copy the whole cookie header while signed in."
            return
        }
        YouTubeAuth.save(cookie: cookie)
        message = "YouTube Music connected."
        Task { await refresh(); await sync.refreshInventory() }
    }

    @MainActor
    private func refresh() async {
        spotifyConnected = await SpotifyAuth.shared.isConnected
        if spotifyConnected {
            let session = try? await SpotifyAuth.shared.accessToken()
            spotifyUser = session?.username
        } else {
            spotifyUser = nil
        }
        youtubeConnected = YouTubeAuth.isConnected
        qobuzConnected = await QobuzClient.shared.isConnected
        storageUsed = Self.folderSize(Storage.musicFolder)
    }

    @MainActor private func deleteAllDownloads() {
        let context = Storage.container.mainContext
        for t in (try? context.fetch(FetchDescriptor<Track>(predicate: #Predicate { $0.localFile != nil }))) ?? [] {
            DownloadManager.shared.delete(t)
        }
        storageUsed = Self.folderSize(Storage.musicFolder)
    }

    static func folderSize(_ url: URL) -> String {
        let files = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let bytes = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

private struct PasteCredentialView: View {
    let title: String
    let help: String
    let onSubmit: (String) -> Void
    @State private var value = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                TextField("Paste here", text: $value, axis: .vertical)
                    .lineLimit(3...8)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.footnote, design: .monospaced))
            } footer: { Text(help) }
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Connect") { onSubmit(value) }.disabled(value.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }
}

/// Connects the listener's own Qobuz subscription (email + password, or a pasted token).
private struct QobuzLoginView: View {
    let onDone: (Bool) -> Void
    @State private var email = ""
    @State private var password = ""
    @State private var token = ""
    @State private var useToken = false
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Form {
            Picker("Sign in with", selection: $useToken) {
                Text("Email").tag(false)
                Text("Token").tag(true)
            }
            .pickerStyle(.segmented)
            if useToken {
                SecureField("user_auth_token", text: $token)
            } else {
                TextField("Email", text: $email).textContentType(.username).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Password", text: $password).textContentType(.password)
            }
            Section {
                Button {
                    Task { await submit() }
                } label: {
                    if working { ProgressView() } else { Text("Connect") }
                }
                .disabled(working || (useToken ? token.isEmpty : (email.isEmpty || password.isEmpty)))
                if let error { Text(error).foregroundStyle(.orange).font(.caption) }
            } footer: {
                Text("Needs a paid Qobuz plan. Your password goes to Qobuz once to get a token; Stash keeps only the token.")
            }
        }
        .navigationTitle("Connect Qobuz").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { onDone(false) } } }
    }

    @MainActor
    private func submit() async {
        working = true
        defer { working = false }
        let result: QobuzClient.LoginResult
        if useToken {
            result = await QobuzClient.shared.login(token: token)
        } else {
            result = await QobuzClient.shared.login(email: email, password: password)
        }
        password = ""
        switch result {
        case .ok: onDone(true)
        case .invalidCredentials: error = "Qobuz didn't accept that login."
        case .freeAccount: error = "This Qobuz account has no streaming plan, so it can't serve lossless."
        case .failed: error = "Couldn't reach Qobuz. Try again."
        }
    }
}
