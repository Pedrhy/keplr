# Keplr — Native Rust + Qt 6/QML Development Checklist

## Architecture
- [x] Standalone `rust_core/` Cargo staticlib with C-ABI bridge (`rust_core/include/keplr_core.h`)
- [x] Native C++20 + Qt 6.8 QML frontend (`qt_ui/`) with `libmpv` OpenGL FBO rendering (`MpvVideoItem`)

## Phase 1: Native Foundation & Playback Fixes
- [x] Standalone `keplr.exe` launches with zero localhost sockets and zero WebView2/Edge DLLs
- [x] Native `mpv_render_context` OpenGL FBO rendering (Hardware decoding, HDR metadata hint, correct orientation)
- [x] Fixed timeline seeking while playing and paused (`seek <sec> absolute+exact`, drag lock, no relative 10s conflict)
- [x] Fixed `MpvEngine` event loop throttling so position and telemetry never starve under continuous FPS events

## Phase 2: Complete UI Redesign, Themes & Layouts
- [x] Two clean interface modes (`Standard`, `Minimal`) + floating Picture-in-Picture (`PiP`) with persisted layout & debounced window sizing
- [x] Hideable, resizable, left/right-dockable playlist drawer (`Ctrl+L`) reserving zero space when hidden
- [x] Auto-hiding playback controls & cursor in playback/fullscreen while staying visible when paused
- [x] VLC-style native right-click video context menu (`VideoContextMenu.qml`)
- [x] Cleaner primary toolbar (`Previous`, `Play/Pause`, `Stop`, `Next`, `Volume`, 3-state `Repeat`, `Playlist`, `Fullscreen`)
- [x] Liquid Glass & Appearance System (6 built-in themes incl. Liquid Glass Dark/Light, Windows DWM Acrylic/blur, custom palette/opacity/radius, import/export)

## Phase 3: Playlist, Streaming & IPTV
- [x] SQLite WAL + FTS5 schema with 50,000+ virtualized playlist model (`VirtualPlaylistModel`)
- [x] Async M3U/M3U8, PLS, XSPF parsers & exporters with cancellation
- [x] Direct URL streaming (HTTP/HTTPS/RTSP, saved streams, configurable User-Agent & buffers)
- [x] IPTV mode + XMLTV EPG parser + now/next schedules

## Phase 4: Advanced Playback, Media Info & Shortcuts
- [x] Accurate Video & Media Information window (`MediaInfoDialog.qml`) + Telemetry HUD (`StatsOverlay.qml`) + copy summary
- [x] Audio/subtitle track selection, external subtitles, delays, speed, frame step, crop, rotation, aspect, filters, screenshot, resume
- [x] Customizable keyboard shortcut editor with conflict detection

## Phase 5: Recording, Clipping, PiP, Thumbnails & Audio
- [x] Clipping & Recording Workspace (`ClipStudioWindow.qml`, lossless copy, re-encode, remux, stream capture)
- [x] Native Picture-in-Picture floating window (`PipWindow.qml`, always-on-top, GL handoff)
- [x] Async FFmpeg timeline hover thumbnails (`ThumbnailProvider`) + disk cache
- [x] 10-band Audio Equalizer + WASAPI Loopback FFT Spectrum Visualizer

## Phase 6: Media Library & Plugins
- [x] Async Media Library scanner (`FFprobe` metadata, FTS5 search, continue watching, favorites)
- [x] Sandboxed Plugin Manager (SemVer compatibility, permission gating, error isolation)

## Phase 7: Verification, Packaging & Release
- [x] Rust core unit & 50,000-entry SQLite/FTS5 benchmark tests (`cargo test`)
- [x] Qt Test GUI & `libmpv` integration suite (`keplr_gui_tests.exe`) covering Section 14 scenarios
- [x] Portable build script (`scripts/build_portable.ps1`) & Inno Setup installer (`installer/keplr_setup.iss`)
