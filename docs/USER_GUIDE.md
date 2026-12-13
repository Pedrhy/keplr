# Keplr — User Guide

## Keyboard Shortcuts (Default)

| Action | Default Key |
|---|---|
| Play / Pause | `Space` |
| Stop | `S` |
| Frame Step Forward / Back | `.` / `,` |
| Speed +0.1x / -0.1x / Reset | `]` / `[` / `Backspace` |
| A-B Repeat Toggle | `L` |
| Seek ±5s / ±30s | `Left`/`Right` · `Ctrl+Left`/`Ctrl+Right` |
| Volume Up / Down / Mute | `Up`/`Down` · `M` |
| Cycle Audio / Subtitle Track | `A` / `V` |
| Toggle Subtitles | `Shift+V` |
| Fullscreen | `F` |
| Picture-in-Picture | `Ctrl+P` |
| Screenshot | `Ctrl+S` |
| Playback Telemetry Overlay | `I` |
| Next / Previous Playlist Item | `N` / `P` |
| Toggle Playlist Drawer | `Ctrl+L` |
| Open Jellyfin Media Server Plugin | `Ctrl+J` |
| Mark Clip In / Out | `Ctrl+[` / `Ctrl+]` |
| Open File / Stream URL | `Ctrl+O` / `Ctrl+U` |

All shortcuts can be customized with live conflict detection in **Settings → Keyboard Shortcuts**.

## Portable Mode

Create an empty file named `portable.flag` alongside `keplr.exe` (or pass `--portable`) to store configuration, database, cache, themes, and plugins inside `./data/` next to the binary.

## Windows File Associations

Open **Settings -> General & Interface** and click **Register File Associations** (or **Set as Default Player** to jump straight to Windows Default Apps for Keplr) to integrate `.mp4`, `.mkv`, `.webm`, `.avi`, `.flac`, `.m3u8`, and more into Windows Explorer's **Open with** menu even when using the Portable build.
