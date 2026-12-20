# ByeTunes 🎵

Want the hotd0g-based s0da edition instead (no VPN, no pairing, faster)? [Switch to the `s0da` branch](https://github.com/EduAlexxis/ByeTunes/tree/s0da).

**Say goodbye to iTunes sync!**

ByeTunes is a native iOS app that lets you inject music (MP3, M4A, FLAC, WAV, Opus) directly into your device's media library, without needing a computer connection for every sync. It communicates directly with the iOS media database, giving you the power to manage your music on your terms.

## Features

-   **Direct Music Injection**: Add songs to your Apple Music library without a PC.
-   **Pair This iPhone** (iOS 27+): Pair the phone with itself, no computer or pairing file needed.
-   **Mobile Data Mode**: Connect and inject without Wi-Fi.
-   **Playlists**: Create and manage playlists, folders, covers and descriptions, and pin playlists, albums and artists to Music.
-   **Smart Playlists**: Real smart playlists that Music keeps up to date by itself, with a rule editor like the one in Music.
-   **On-Device Library**: Browse, sort, filter and delete the songs on your device, with quality badges and library repair tools.
-   **Favorites**: Favorite injected songs from Music, with tools to repair older ones.
-   **Backups & Storage**: Library snapshots and backups, and a storage screen to see what the app uses.
-   **iPhone Duo Support**: Two-pane layouts for wide screens, and Picture in Picture on the inner display.
-   **In-App Updates**: Download new versions inside the app and open them with your installer.
-   (DISABLED FOR NOW) **Ringtone Manager** (iOS 16-18): Inject custom ringtones (`.m4r` and `.mp3` auto-conversion).

## Compilation Instructions

To build ByeTunes yourself, you'll need a Mac with Xcode.

### Prerequisites

1.  **Xcode**: Version 15+ recommended.
2.  **iOS Device**: Running iOS 16.0 or later. Pair This iPhone needs iOS 27 or later.

### External Libraries

ByeTunes relies on `idevice` (a `libimobiledevice` alternative) to talk to the iOS internal file system. **These files are NOT included in this repository** for licensing/size reasons.

To compile the app, you need to obtain these two files and place them in the `MusicManager/` directory:

1.  `libidevice_ffi.a` (Static Library)
2.  `idevice.h` (Header File)

You can find idevice and compile it from here: [https://github.com/jkcoxson/idevice](https://github.com/jkcoxson/idevice)

*If you don't have these files, the project will not compile.*

### Backend Configuration

ByeTunes talks to a backend for downloads and metadata. The app reads the backend address from `MusicManager/Config.plist`, which is not included in this repository.

1.  Copy `Config.example.plist` to `MusicManager/Config.plist`.
2.  Replace the placeholder value of `ByeTunesApiUrl` with the address of your own backend.

Without this file the app falls back to a local placeholder address and downloads will not work.

### Build Steps

1.  Install Rust:
    ```bash
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
    ```
2.  Add the ios Arch:
    ```bash
    rustup target add aarch64-apple-ios
    ```
    
3.  Install Xcode Command Line Tools if you don't have it already installed:
    ```bash
    xcode-select --install
    ```

4.  Clone the repo:
    ```bash
    git clone https://github.com/jkcoxson/idevice
    ```

5.  Set a deployment target:
    ```bash
    export IPHONEOS_DEPLOYMENT_TARGET=xx.x
    ```

6.  Run the cargo build:
    ```bash
    cargo build --release --package idevice-ffi --target aarch64-apple-ios
    ```
Inside the idevice folder find: idevice.h and libidevice_ffi.a. Move them inside the project in Xcode, make sure you create **Bridging-Header.h**
Inside your Xcode project and make sure you add:

 ```bash
    #import "idevice.h"
```

**In Project Settings > Build Phases > Link Binary With Libraries, make sure libidevice_ffi.a is listed.**

## How to Use

1. **LocalDevVPN**:
    - Download LocalDevVPN from the App Store/Altstore PAL https://apps.apple.com/us/app/localdevvpn/id6755608044.
    - Open it and tap Connect. ByeTunes needs it connected to reach your device.

2.  **Pairing**: On first launch, pick one of the two methods. You can switch later in Settings > Pairing Method.

    **Pair This iPhone** (iOS 27 or later, no computer needed):
    -   Tap **Pair This iPhone** and follow the steps.
    -   In Settings > Privacy & Security > Developer Mode, tap **Pair with ByeTunes**.
    -   Leave the app and type in the PIN shown in the Picture in Picture window.

    **Pairing File** (any supported iOS version):
    -   Download idevice_pair, refer to https://github.com/jkcoxson/idevice_pair .
    -   Generate your `pairing file`.
    -   Export it from your computer and Airdrop/Save it to your iPhone.
    -   Import it into ByeTunes, or use **Add the file manually** to save it from the Files app.

3.  **Add Music**:
    -   Tap "Add Songs" and select files from your Files app, or download songs from the Download tab.
    -   Hit "Inject to Device" and watch the magic happen.

4.  **No Wi-Fi?** Use **Mobile Data Mode**. ByeTunes guides you through Airplane Mode, leave Wi-Fi off and LocalDevVPN connected. There is a how-to screen in Settings.

5.  **Updating**: When a new version is out, tap **Download Update** in the update card or in Settings > Version. ByeTunes downloads the IPA and opens the share sheet so you can choose your installer.

## Notes

-   **Signed Apps**: If you install this via a signing service (Signulous, AltStore, etc.), the app includes a fix (`asCopy: true`) to ensure file importing works correctly without crashing.
-   **Backup**: Always good to have a backup of your music library before messing with database injection!

## License & Hosted Backend

The source code is licensed under the [MIT License](LICENSE).

The official ByeTunes download/metadata server is a separate hosted service and is **not** covered by that license. You are welcome to fork, modify and share ByeTunes under the MIT License, but modified builds must run their own backend instead of using the official one. Linking to this repository's releases is preferred over re-uploading them. See [BACKEND_TERMS.md](BACKEND_TERMS.md) for details.

## Support & Bug Reporting

Found a bug? We'd love to fix it!

1.  **Report Issues**: Open a ticket on [GitHub Issues](https://github.com/EduAlexxis/ByeTunes/issues).
2.  **Join the Community**: Chat with us on [Discord](https://discord.gg/dDQ4P4SyKJ).
3.  **Attach Debug Logs**:
    *   If you are experiencing injection failures, please use the **Debug Options** under delte library inside settings.
    *   This includes a "Debug Logs" screen where you can copy the app logs.
    *   Please attach these logs to your issue report—they help us solve problems much faster!

---
*Created with ❤️ by EduAlexxis*
