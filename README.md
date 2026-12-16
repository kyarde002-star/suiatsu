# Stash for iOS

A native SwiftUI port of [Stash](https://github.com/rawnaldclark/Stash). It mirrors your Spotify and YouTube Music libraries on your iPhone, then lets you stream or download them. Requires iOS 17 or later.

## Build it

You need a Mac with Xcode 15 or later.

```bash
brew install xcodegen
cd StashiOS
xcodegen            # creates Stash.xcodeproj from project.yml
open Stash.xcodeproj
```

In Xcode, open **Signing & Capabilities** and pick your team. A free Apple ID works, but apps installed with a free ID expire after 7 days. Then run the app on your phone.

**No XcodeGen?** In Xcode, create a new iOS App called Stash (SwiftUI interface, SwiftData storage), delete the generated Swift files, and drag the `Stash/` folder into the project. Then, under Signing & Capabilities, add **Background Modes** and turn on **Audio** and **Background fetch**.

This app won't pass App Store review because it relies on unofficial logins. To install it, build it straight from Xcode or sideload it, for example with AltStore or SideStore.

## What's in it

| Area | Files | Ported from |
|---|---|---|
| Spotify sign-in (`sp_dc` cookie, TOTP token, client token, hash rescrape) | `Spotify/SpotifyAuth.swift` | `core/auth/spotify/*` |
| Spotify library (playlists and folders, Liked Songs, mixes, search, like button) | `Spotify/SpotifyClient.swift` | `data/spotify/SpotifyApiClient.kt` + parsers |
| YouTube Music sign-in (cookie + SAPISIDHASH) and InnerTube clients | `YouTube/InnerTube.swift` | `InnerTubeClient.kt`, `YouTubeCookieHelper.kt` |
| YouTube Music library (Liked Music, playlists, home mixes, continuations, search) | `YouTube/YTMusicClient.swift` | `YTMusicApiClient.kt` |
| Lossless from **your own** Qobuz account | `Qobuz/QobuzClient.swift` | `lossless/qbdlx/*` (direct account only) |
| Choosing the playback source, AVPlayer engine, background audio, lock screen | `Playback/*` | `core/media` |
| Offline downloads (FLAC from Qobuz, otherwise AAC from YouTube) | `Downloads/DownloadManager.swift` | `data/download` |
| Library sync | `Sync/SyncEngine.swift` | Sync workers |
| Synced lyrics (LRCLIB) | `Lyrics/Lyrics.swift` | `data/lyrics` (LRCLIB + LRC parser) |
| Screens: Home, Library, Playlist, Search, Sync, Now Playing (lyrics, queue), Settings | `UI/*` | `feature/*` |

Your logins are stored in the iOS Keychain and are only ever sent to the service they belong to. Your library is stored on the device with SwiftData.

## Where audio comes from

1. **The downloaded file**, if the song is saved on your phone.
2. **Your Qobuz account (FLAC)**, if you've connected one and the quality setting is Lossless.
3. **YouTube Music (AAC)**: songs from Spotify are matched to YouTube Music by a songs-only search.

The project's shared Tidal relay and the JioSaavn fallback were not ported. Both give people lossless or paid audio without a subscription of their own. Without a Qobuz account, everything plays and downloads as AAC from YouTube Music.

## Differences from Android

- **No yt-dlp.** The Android app runs yt-dlp (Python), which can't run on iOS. The iOS app asks YouTube's own iOS, VR and visionOS app clients for audio directly. It uses AAC in MP4 when it can and falls back to HLS. Opus/WebM is skipped because AVPlayer can't play it. Each stream URL is tested at its end before use, because a restricted URL plays about 1 MB and then fails. If YouTube changes its rules, this is the first thing that will break. The client versions are kept in `InnerTubeVariant`.
- **Downloads only run while the app is open** (plus a short grace period in the background). iOS doesn't allow anything like Android's WorkManager. The progress is saved, so tapping Sync again picks up where it stopped.
- **Auto-sync** runs when you open the app, at most once every 6 hours, rather than on a schedule.
- **Sign-in** happens in an in-app web view that uses a fresh, private browser session each time. If Google refuses to sign you in there, use **Paste cookie** (Settings › Accounts), the same fallback the Android README describes.

## Not ported yet

These are left for later versions: the equalizer, bass boost, crossfade and normalizer; Chromecast; Listen Together; Last.fm and ListenBrainz scrobbling; Discord status; Daily Discover, Stash Mixes and radios; Wrapped-style stats; Dropbox, OneDrive and Google Drive libraries; SoundCloud; community and sharing features; word-by-word lyrics (LRCLIB gives line-by-line); artist and album pages; manual match fixing; and translations.

## Status

This port has not been compiled yet. It was written without Xcode, and a Swift syntax parser runs cleanly over every file. Expect a handful of compiler errors on your first build, most likely around Swift concurrency checks or SwiftData macros. Please send any you hit and I'll fix them.

The code is licensed GPL-3.0, the same as Stash.
