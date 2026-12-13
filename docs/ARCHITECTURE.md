# Keplr — Native Rust Core + Qt 6/QML Desktop Architecture

## 1. System Overview

Keplr combines a **Rust backend (`rust_core/`)** linked statically via C-ABI FFI into a **native C++20 / Qt 6.8 Quick (QML) desktop application (`qt_ui/`)** with direct **GPU OpenGL FBO `libmpv` rendering (`MpvVideoItem`)** — completely free of Edge WebView2, Chromium, or localhost servers.

```
+-------------------------------------------------------------------------+
|               Native Qt 6 Quick / QML Presentation Layer (qt_ui/qml)    |
|  MpvVideoItem (OpenGL FBO) | Auto-Hide Transport | Virtual Playlist     |
|  Standard / Minimal Modes  | Liquid Glass Themes | VLC Context Menu |
|  PiP | Media Info | Clip Studio | EQ/FFT | IPTV EPG | Library | Plugins |
+-----------------------------------+-------------------------------------+
                                    | C++20 Qt Bridge (qt_ui/bridge)
                                    | KeplrBackend, VirtualPlaylistModel,
                                    | MpvVideoItem, ThumbnailProvider,
                                    | NativeWindowFx (Win32/DWM Acrylic)
+-----------------------------------v-------------------------------------+
|                    Rust Core Static Library (rust_core)                 |
|  C-ABI JSON RPC & EventBus (ffi_api.rs / include/keplr_core.h)           |
|  playback/ | playlist/ | iptv/ | streaming/ | clipping/ | recording/    |
|  library/ | thumbnails/ | audio/ (10-band EQ + WASAPI FFT) | themes/    |
|  settings/ | shortcuts/ | plugins/ | updates/ | database/ (SQLite WAL)  |
+------+----------------+---------------+---------------------+-----------+
       |                |               |                     |
       v                v               v                     v
+--------------+ +-------------+ +--------------+ +-----------------------+
|  libmpv-2    | |  SQLite 3   | | FFmpeg/Probe | |   Tokio Async Runtime |
| (mpv_render_ | |  WAL + FTS5 | | Subprocesses | |   & Worker Pools      |
|  context GL) | |  (rusqlite) | |              | |                       |
+--------------+ +-------------+ +--------------+ +-----------------------+
```

## 2. Native `libmpv` Video Rendering Strategy

1. **In-Process OpenGL FBO Surface (`qt_ui/bridge/MpvVideoItem.cpp`)**:
   - Qt Quick runs on the OpenGL RHI (`QSGRendererInterface::OpenGL`) with shared GL contexts (`Qt::AA_ShareOpenGLContexts`).
   - `MpvVideoItem` subclasses `QQuickFramebufferObject` and initializes `mpv_render_context` (`MPV_RENDER_API_TYPE_OPENGL`) on Qt's scene-graph render thread.
   - `libmpv` runs with `--vo=libmpv`, `--hwdec=auto-safe`, `--target-colorspace-hint=yes`, keeping decoded GPU frames in VRAM for zero-copy compositing at display refresh rate alongside QML overlays.
2. **Seamless Picture-in-Picture (PiP)**:
   - Enabling PiP deactivates `Main`'s `MpvVideoItem` (`active: false`) and activates `PipWindow`'s `MpvVideoItem` (`active: true`), cleanly handing off `mpv_render_context` ownership without recreating `mpv_handle` or interrupting playback.
3. **Windows 10/11 Native Window Composition (`qt_ui/bridge/NativeWindowFx.cpp`)**:
   - Uses `DwmSetWindowAttribute` (immersive dark titlebar + Acrylic backdrop on Windows 11 22H2+) with Windows 10 `SetWindowCompositionAttribute` fallback and Win32 `SetWindowPos` Always-On-Top z-order management.

## 3. Critical Playback & UI Fixes Applied

- **Timeline Absolute Seeking**: `TimelineBar.qml` decouples pointer drag state (`dragging`/`settling`) from `time-pos` polling, never steals keyboard focus (preventing accidental 10-second `ArrowRight`/`ArrowLeft` skips), and dispatches `seek <sec> absolute+exact` across press, drag, release, and paused states.
- **Non-Starving `mpv` Event Loop**: `rust_core/src/playback/engine.rs` flushes throttled `playback://state` (50 ms) and `playback://stats` (200 ms) at the end of every event-loop iteration rather than only on `MPV_EVENT_NONE`, preventing telemetry or clock stalls during continuous 30/60 FPS playback.
- **Full-State Repeat & EOF Handling**: Observes `eof-reached` alongside `keep-open=yes` so `Repeat Off`, `Repeat All`, and `Repeat One` operate deterministically across local playback and virtual playlist queues.
- **Hideable Zero-Space Playlist & Auto-Hide Controls**: Collapsing the playlist drawer reclaims 100% of stage width; playback state changes only wake the auto-hide timer on play/pause/media transitions (not on every position tick), hiding controls & cursor after the configured delay while staying visible when paused.
