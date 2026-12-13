# GlowBobbin 🪡🧵

A native macOS music player for local files and Jellyfin. Built with AppKit and AVFoundation, with an original skin and support for classic Winamp `.wsz` skins.

![GlowBobbin’s player, equalizer, and playlist with sample music](docs/screenshots/player.png)

- **Classic player** with dockable windows, a 10-band EQ, a spectrum analyzer, and an oscilloscope.
- **Local music** with folder browsing, drag-and-drop playback, and M3U and PLS playlist support.
- **Jellyfin** with Quick Connect, music and playlist browsing, and downloads for offline playback.

## Run locally

Requires macOS 13 or newer and a Swift 6 toolchain.

```sh
./bundle.sh release
open GlowBobbin.app
```

- Drag files or folders onto the playlist, or press **⌘O** to open files.
- Choose **File → Load Skin…** to use your own `.wsz` skin.
- To connect Jellyfin, open **Settings → Remote Servers → Add Server…**, enter your server URL, and approve the Quick Connect code in a signed-in Jellyfin client. Open **Windows → Remote Servers…** to browse. Use **Download** to save music for offline playback.

## Jellyfin browser

![GlowBobbin’s Jellyfin browser showing a sample song library](docs/screenshots/jellyfin.png)

Both screenshots use demo music data. The player uses GlowBobbin’s built-in skin.

## Development and credits

Run `swift test` for the test suite. See the [development guide](docs/DEVELOPMENT.md) and [architecture notes](docs/ARCHITECTURE.md) for more.

GlowBobbin is [MIT-licensed](LICENSE). The [third-party notice](NOTICE) credits Jordan Eldredge’s Webamp for the classic sprite coordinates and bitmap font mapping and includes Webamp’s MIT license. The [artwork notice](Resources/THIRD_PARTY_NOTICES.md) covers the Jellyfin icon.
