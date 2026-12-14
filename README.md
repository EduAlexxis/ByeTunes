# ByeTunes s0da Edition 🎵

**[ Download the latest s0da build](https://github.com/EduAlexxis/ByeTunes/raw/s0da/IPA/ByeTunes-s0da.ipa)**

Looking for mainline ByeTunes instead? [Switch to the `main` branch](https://github.com/EduAlexxis/ByeTunes/tree/main).

**Say goodbye to iTunes sync!**

ByeTunes is a native iOS app that lets you inject music (MP3, M4A, FLAC, WAV, Opus) directly into your device's media library, no computer needed. The s0da branch does this through **hotd0g**, a sandbox escape that runs entirely on-device — no VPN, no pairing file, no external library to build. It just talks to the filesystem directly.

hotd0g was found by [lostfnm](https://github.com/lostfnm/hotd0g). This branch uses [blobswap](https://github.com/YangJiiii/blobswap) by [YangJiiii](https://github.com/YangJiiii), a cleaner re-implementation of it.

One catch: it needs the `com.apple.developer.siri` entitlement, which only a **paid** Apple Developer account gets. A free/personal team cert won't work, and the app will tell you if it isn't granted.

## Features

- **Direct Music Injection**: Add songs to your library without a PC.
- **Playlists**: Create and manage playlists, folders, covers and descriptions, pin playlists/albums/artists to Music.
- **Smart Playlists**: Real smart playlists that Music keeps up to date, with a rule editor like the one in Music.
- **On-Device Library**: Browse, sort, filter and delete songs, with quality badges and repair tools.
- **Favorites**: Favorite injected songs from Music, with repair tools for older ones.
- **Backups & Storage**: Library snapshots and backups, plus a storage screen to see what the app uses.
- **iPhone Duo Support**: Two-pane layouts for wide screens, and Picture in Picture on the inner display.
- **In-App Updates**: Download new versions inside the app and open them with your installer.

## Compilation Instructions

You'll need a Mac with Xcode.

1. **Xcode**: Version 15+.
2. **A paid Apple Developer account** — required for the `com.apple.developer.siri` entitlement hotd0g needs.
3. Open `MusicManager.xcodeproj` and build. That's it — no idevice, no Rust, no static libraries to fetch and drop in.

### Backend Configuration

ByeTunes talks to a backend for downloads and metadata. Copy `Config.example.plist` to `MusicManager/Config.plist` and set `ByeTunesApiUrl` to your own backend. Without it, the app falls back to a placeholder and downloads won't work.

## How to Use

1. Open the app — it connects to your library on its own, nothing to pair or set up first.
2. Tap "Add Songs" and pick files, or grab something from the Download tab.
3. Hit "Inject to Device."
4. New version out? Tap **Download Update** in Settings > Version, it'll hand you the IPA to install.

## Notes

- If you sideload this (Sideloadly, AltStore, etc.), the app already handles the `asCopy: true` fix so file importing doesn't crash.
- Back up your library before messing with database injection. Always.

## License & Hosted Backend

Source is [MIT licensed](LICENSE). The official download/metadata backend is a separate hosted service, not covered by that license — fork and modify ByeTunes freely, but run your own backend instead of the official one. See [BACKEND_TERMS.md](BACKEND_TERMS.md).

## Credits

- [EduAlexxis](https://github.com/EduAlexxis)
- [stossy11](https://github.com/stossy11)
- u/Zephyrax_g14
- [lostfnm](https://github.com/lostfnm/hotd0g) — found the exploit behind hotd0g
- [YangJiiii](https://github.com/YangJiiii/blobswap) — blobswap, a simpler re-implementation of hotd0g

## Support & Bug Reporting

Found a bug? Open a ticket on [GitHub Issues](https://github.com/EduAlexxis/ByeTunes/issues) or come chat on [Discord](https://discord.gg/dDQ4P4SyKJ). If you're hitting injection failures, grab the logs from Debug Options (under delete library in Settings) and attach them — helps a lot.

---
*Created with ❤️ by EduAlexxis*
