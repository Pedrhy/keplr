# Keplr

**Keplr** is a fast, modular native Windows desktop media player built with **Rust**, **Qt 6 Quick (QML)**, **libmpv**, **FFmpeg**, and **SQLite** — delivering zero-copy GPU OpenGL rendering, Liquid Glass translucency, distraction-free Minimal Mode, 50,000+ entry virtualized playlists, IPTV/XMLTV EPG, and lossless FFmpeg video clipping with zero browser/WebView overhead.

![Keplr Standard Mode — Liquid Glass Dark](docs/screenshots/standard-liquid-glass.png)

## Features

- **Native `libmpv` Rendering (`OpenGL FBO`)**: Hardware-accelerated decoding (`auto-safe`), HDR-to-SDR tone-mapping (`spline`), optional HDR passthrough, frame stepping, rotation/crop/aspect controls, and real-time codec telemetry.
- **Liquid Glass & Custom Themes**: Standard Dark, Standard Light, OLED Black, Liquid Glass (Dark Glass / Light Glass with configurable blur & transparency + Windows DWM backdrop), and dual-accent custom themes.
- **Standard & Minimal Interface Modes + Picture-in-Picture**: Unified 3-zone frameless header in Standard Mode, edge-to-edge Minimal Mode with auto-hiding floating HUD, and a frameless always-on-top Picture-in-Picture mini-player.
- **High-Scale Playlist & IPTV Engine**: SQLite WAL + FTS5 backed virtualized playlist drawer supporting 50,000+ entries, M3U/M3U8/PLS/XSPF import & export, and XMLTV EPG guide support.
- **Clipping & Recording Studio**: Stream-copy lossless trimming, custom re-encoding, and stream capture using FFmpeg/FFprobe without interrupting active playback.
- **Audio Equalizer & Custom Shortcuts**: 10-band equalizer presets, interactive shortcut editor with live conflict checks, and customizable bottom-right toolbar layout & drawer collapse preferences.
- **Standalone Drop-In Plugin Ecosystem**: Keplr ships clean with zero preinstalled plugins. Add external `.keplr-plugin` / `.zip` archives or plugin folders anytime via **Plugins → + Install Plugin** (or drag-and-drop onto the player window), with sandboxed permissions, dynamic QML workspaces (`entryQml`) and video overlays (`overlayQml`), async HTTP, and background theme audio. An optional standalone **Jellyfin Client** plugin (`keplr-jellyfin.keplr-plugin` with Intro Skipper, Theme Music, and one-click **← Back to Jellyfin**) is available on [Releases](../../releases).
- **Windows File Associations**: Built-in `"Open with"` and Windows **Default Apps** integration (`Settings -> General & Interface`) for both Installed and Portable builds.

## Screenshots

| Minimal Mode HUD | Virtualized Playlist & Subtitles |
|---|---|
| ![Keplr Minimal Mode](docs/screenshots/minimal-mode.png) | ![Keplr Playlist Drawer](docs/screenshots/playlist-and-tools.png) |

| Appearance & Liquid Glass Settings |
|---|
| ![Keplr Appearance Settings](docs/screenshots/settings-themes.png) |

## Installation (Windows 10 / 11 x64)

Choose whichever distribution fits your workflow from the [Releases](../../releases) page:

1. **Windows Installer (`Keplr-Setup-win64.exe`)**
   - Installs Keplr per-user (no admin required) or system-wide, adds Start Menu / optional Desktop shortcuts, and registers Keplr in Windows **"Open with"** and **Default Apps**.
   - Stores configuration, playlists, and library data in `%APPDATA%\Keplr`.
2. **Portable Archive (`Keplr-Portable-win64.zip`)**
   - Extract anywhere and run `keplr.exe`.
   - Includes a `portable.flag` marker beside `keplr.exe` so all settings, playlists, and SQLite data stay self-contained inside `./data/`.
   - You can still click **Settings → General & Interface → Register File Associations / Set as Default Player** at any time to register Keplr with Windows.

> [!NOTE]
> **Windows SmartScreen Notice (Unsigned Early Releases):** Early open-source builds are not yet Authenticode-signed. When launching `Keplr-Setup-win64.exe` or `keplr.exe` for the first time, Microsoft Defender SmartScreen may display *"Windows protected your PC"*. Verify the file's checksum against `SHA256SUMS.txt`, then click **More info → Run anyway**.

## Documentation

- [User Guide & Keyboard Shortcuts](docs/USER_GUIDE.md)
- [Architecture Overview](docs/ARCHITECTURE.md)
- [Plugin API Specification](docs/PLUGIN_API.md)

## Building from Source

### Prerequisites

- **Windows 10/11 (x64)** with **Visual Studio 2022 Build Tools** (Desktop development with C++)
- **Rust** (stable toolchain via `rustup`)
- **Qt 6.8+** (`msvc2022_64`, including Quick, QuickControls2, Svg, ShaderTools)
- **CMake 3.24+**, **Ninja**, and **Inno Setup 6** *(optional, for building the Setup installer)*
- **FFmpeg / FFprobe** on `PATH` *(optional, required for Clip Studio, thumbnail previews, and GUI tests)*

### Build & Run

```powershell
# 1. Fetch prebuilt libmpv SDK into third_party/libmpv/
.\scripts\setup_deps.ps1

# 2. Run Rust core unit & 50k SQLite benchmark tests
cargo test --manifest-path rust_core/Cargo.toml --release

# 3. Build Release Portable ZIP + Windows Setup Installer + SHA256SUMS.txt into dist/
.\scripts\build_installer.ps1
```

## License

Keplr is licensed under the **GNU General Public License v3.0** — see [LICENSE](LICENSE) for full details.
