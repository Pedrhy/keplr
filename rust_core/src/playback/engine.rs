use crate::app::paths::AppPaths;
use crate::database::Database;
use crate::events::EventBus;
use crate::playback::ffi::*;
use crate::playback::stats::{HistoryEntry, MediaTrack, PlaybackState, PlaybackStats};
use crate::playback::sub_sanitizer::{
    cleanup_temp_subs_dir, prepare_sanitized_external_subtitle, prepare_sanitized_subtitle, temp_subs_dir,
};
use crate::settings::SettingsStore;
use anyhow::Result;
use chrono::Utc;
use rusqlite::params;
use serde_json::Value;
use std::collections::HashMap;
use std::ffi::CString;
use std::os::raw::c_int;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, RwLock};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

struct SendMpvHandle(*mut mpv_handle);
unsafe impl Send for SendMpvHandle {}
unsafe impl Sync for SendMpvHandle {}

#[repr(u64)]
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
enum ObsId {
    Pause = 1,
    CoreIdle = 2,
    TimePos = 3,
    Duration = 4,
    Seekable = 5,
    Speed = 6,
    Volume = 7,
    Mute = 8,
    MediaTitle = 9,
    Path = 10,
    TrackList = 11,
    Aid = 12,
    Sid = 13,
    SubVisibility = 14,
    SubDelay = 15,
    AudioDelay = 16,
    AbLoopA = 17,
    AbLoopB = 18,
    VideoRotate = 19,
    VideoAspect = 20,
    Deinterlace = 21,
    EofReached = 22,
    // Stats
    VideoW = 101,
    VideoH = 102,
    ContainerFps = 103,
    EstimatedVfFps = 104,
    DisplayFps = 105,
    VideoCodec = 106,
    AudioCodec = 107,
    VideoBitrate = 108,
    AudioBitrate = 109,
    HwdecCurrent = 110,
    CurrentVo = 111,
    FrameDropCount = 112,
    DecoderFrameDropCount = 113,
    VoDelayedFrameCount = 114,
    EstimatedFrameCount = 115,
    EstimatedFrameNumber = 116,
    VideoPixelFormat = 117,
    VideoColorMatrix = 118,
    VideoPrimaries = 119,
    VideoGamma = 120,
    VideoSigPeak = 121,
    CacheBufferingState = 122,
    DemuxerCacheDuration = 123,
    DemuxerCacheState = 124,
    PausedForCache = 125,
    AudioSampleRate = 126,
    AudioChannels = 127,
    VideoFormat = 128,
    FileFormat = 129,
    FileSize = 130,
    VideoBpp = 131,
    AudioFormat = 132,
}

impl ObsId {
    fn from_u64(v: u64) -> Option<Self> {
        match v {
            1 => Some(Self::Pause),
            2 => Some(Self::CoreIdle),
            3 => Some(Self::TimePos),
            4 => Some(Self::Duration),
            5 => Some(Self::Seekable),
            6 => Some(Self::Speed),
            7 => Some(Self::Volume),
            8 => Some(Self::Mute),
            9 => Some(Self::MediaTitle),
            10 => Some(Self::Path),
            11 => Some(Self::TrackList),
            12 => Some(Self::Aid),
            13 => Some(Self::Sid),
            14 => Some(Self::SubVisibility),
            15 => Some(Self::SubDelay),
            16 => Some(Self::AudioDelay),
            17 => Some(Self::AbLoopA),
            18 => Some(Self::AbLoopB),
            19 => Some(Self::VideoRotate),
            20 => Some(Self::VideoAspect),
            21 => Some(Self::Deinterlace),
            22 => Some(Self::EofReached),
            101 => Some(Self::VideoW),
            102 => Some(Self::VideoH),
            103 => Some(Self::ContainerFps),
            104 => Some(Self::EstimatedVfFps),
            105 => Some(Self::DisplayFps),
            106 => Some(Self::VideoCodec),
            107 => Some(Self::AudioCodec),
            108 => Some(Self::VideoBitrate),
            109 => Some(Self::AudioBitrate),
            110 => Some(Self::HwdecCurrent),
            111 => Some(Self::CurrentVo),
            112 => Some(Self::FrameDropCount),
            113 => Some(Self::DecoderFrameDropCount),
            114 => Some(Self::VoDelayedFrameCount),
            115 => Some(Self::EstimatedFrameCount),
            116 => Some(Self::EstimatedFrameNumber),
            117 => Some(Self::VideoPixelFormat),
            118 => Some(Self::VideoColorMatrix),
            119 => Some(Self::VideoPrimaries),
            120 => Some(Self::VideoGamma),
            121 => Some(Self::VideoSigPeak),
            122 => Some(Self::CacheBufferingState),
            123 => Some(Self::DemuxerCacheDuration),
            124 => Some(Self::DemuxerCacheState),
            125 => Some(Self::PausedForCache),
            126 => Some(Self::AudioSampleRate),
            127 => Some(Self::AudioChannels),
            128 => Some(Self::VideoFormat),
            129 => Some(Self::FileFormat),
            130 => Some(Self::FileSize),
            131 => Some(Self::VideoBpp),
            132 => Some(Self::AudioFormat),
            _ => None,
        }
    }
}

pub struct MpvEngine {
    mpv: SendMpvHandle,
    state: Arc<RwLock<PlaybackState>>,
    stats: Arc<RwLock<PlaybackStats>>,
    title_override: Arc<RwLock<String>>,
    pending_start_sec: Arc<Mutex<f64>>,
    pending_autoplay: Arc<Mutex<Option<bool>>>,
    external_sub_files: Arc<Mutex<HashMap<i64, String>>>,
    raw_sub_order: Arc<Mutex<HashMap<i64, usize>>>,
    sub_sanitize_state: Arc<Mutex<HashMap<(String, i64), Option<PathBuf>>>>,
    running: Arc<AtomicBool>,
    event_thread: Mutex<Option<JoinHandle<()>>>,
    db: Database,
    settings: SettingsStore,
    paths: AppPaths,
    events: EventBus,
}

pub fn normalize_sub_scale(raw: f64) -> f64 {
    // Defensive normalization at the libmpv boundary:
    // values > 3.0 are treated as UI percentages (100% -> 1.0), clamped strictly to [0.5, 2.0].
    let norm = if raw > 3.0 { raw / 100.0 } else { raw };
    if norm.is_finite() {
        norm.clamp(0.5, 2.0)
    } else {
        1.0
    }
}

pub fn sub_scale_from_percent(pct: f64) -> f64 {
    if pct.is_finite() {
        (pct.clamp(50.0, 200.0) / 100.0).clamp(0.5, 2.0)
    } else {
        1.0
    }
}

pub fn normalize_sub_font_size(raw: f64) -> f64 {
    if raw.is_finite() {
        raw.clamp(24.0, 64.0)
    } else {
        42.0
    }
}

fn mpv_set_sub_scale_clamped(ctx: *mut mpv_handle, raw: f64) -> Result<(), String> {
    set_property_f64(ctx, "sub-scale", normalize_sub_scale(raw))
}

fn mpv_set_sub_font_size_clamped(ctx: *mut mpv_handle, raw: f64) -> Result<(), String> {
    set_property_f64(ctx, "sub-font-size", normalize_sub_font_size(raw))
}

fn hex_nibble(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

fn percent_decode(input: &str) -> String {
    if !input.contains('%') {
        return input.to_string();
    }
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let (Some(hi), Some(lo)) = (hex_nibble(bytes[i + 1]), hex_nibble(bytes[i + 2])) {
                out.push((hi << 4) | lo);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn normalize_media_input(raw: &str) -> String {
    let trimmed = raw.trim();
    if let Some(rest) = trimmed.strip_prefix("file:///").or_else(|| trimmed.strip_prefix("FILE:///")) {
        let decoded = percent_decode(rest);
        if cfg!(windows) {
            return decoded;
        }
        return format!("/{decoded}");
    }
    if let Some(rest) = trimmed.strip_prefix("file://").or_else(|| trimmed.strip_prefix("FILE://")) {
        return percent_decode(rest);
    }
    if !trimmed.contains("://") && trimmed.contains('%') && !std::path::Path::new(trimmed).exists() {
        let decoded = percent_decode(trimmed);
        if std::path::Path::new(&decoded).exists() {
            return decoded;
        }
    }
    trimmed.to_string()
}

fn display_title_from_source(source: &str) -> String {
    let decoded = percent_decode(source);
    if let Some(name) = std::path::Path::new(&decoded).file_name().and_then(|n| n.to_str()) {
        if !name.is_empty() {
            return name.to_string();
        }
    }
    decoded
}

impl MpvEngine {
    pub fn start(
        events: EventBus,
        db: Database,
        settings: SettingsStore,
        paths: AppPaths,
    ) -> Result<Arc<Self>> {
        // libmpv requires C LC_NUMERIC locale before mpv_create()
        unsafe {
            let c_loc = CString::new("C").unwrap();
            setlocale(4 /* LC_NUMERIC */, c_loc.as_ptr());
        }

        let ctx = unsafe { mpv_create() };
        if ctx.is_null() {
            anyhow::bail!("mpv_create() returned NULL (check libmpv-2.dll and LC_NUMERIC)");
        }

        // Pre-init configuration for Qt OpenGL render API (vo=libmpv)
        let _ = set_option_str(ctx, "config", "no");
        let _ = set_option_str(ctx, "osc", "no");
        let _ = set_option_str(ctx, "osd-level", "1");
        let _ = set_option_str(ctx, "input-default-bindings", "no");
        let _ = set_option_str(ctx, "input-vo-keyboard", "no");
        let _ = set_option_str(ctx, "idle", "yes");
        let _ = set_option_str(ctx, "keep-open", "yes");
        let _ = set_option_str(ctx, "force-window", "no");
        let _ = set_option_str(ctx, "ytdl", "no");
        let _ = set_option_str(ctx, "vo", "libmpv");

        let hwdec = settings.get_str("playback.hwdec", "auto-safe");
        let video_sync = settings.get_str("playback.videoSync", "audio");
        let hdr_passthrough = settings.get_bool("video.hdrPassthrough", false);

        let _ = set_option_str(ctx, "hwdec", &hwdec);
        let _ = set_option_str(ctx, "video-sync", &video_sync);
        let _ = set_option_str(ctx, "d3d11-exclusive-fs", "no");
        let _ = set_option_str(ctx, "target-colorspace-hint", if hdr_passthrough { "yes" } else { "no" });
        let _ = set_option_str(ctx, "tone-mapping", "spline");
        let _ = set_option_str(ctx, "hdr-compute-peak", "auto");
        let _ = set_option_str(ctx, "gamut-mapping-mode", "perceptual");
        let _ = set_option_str(ctx, "sub-codepage", "UTF-8");
        let _ = set_option_str(ctx, "sub-font", "Segoe UI");
        let _ = set_option_str(ctx, "sub-font-size", "42");
        let _ = set_option_str(ctx, "sub-scale", "1.0");
        let _ = set_option_str(ctx, "sub-scale-by-window", "yes");
        let _ = set_option_str(ctx, "sub-ass-scale-with-window", "no");
        let _ = set_option_str(ctx, "sub-ass-override", "strip");
        let _ = set_option_str(ctx, "sub-ass-force-margins", "yes");
        let _ = set_option_str(ctx, "sub-use-margins", "yes");
        let _ = set_option_str(ctx, "osd-scale", "0.65");
        let _ = set_option_str(ctx, "osd-font-size", "20");

        let rc = unsafe { mpv_initialize(ctx) };
        if rc < 0 {
            unsafe { mpv_terminate_destroy(ctx) };
            anyhow::bail!("mpv_initialize failed: {}", error_to_string(rc));
        }

        let mut initial_state = PlaybackState::default();
        initial_state.paused = false;
        initial_state.volume = settings.get_i64("audio.volume", 85);
        initial_state.speed = settings.get_f64("playback.defaultSpeed", 1.0);
        initial_state.deinterlace = settings.get_str("video.deinterlace", "auto");
        initial_state.aspect_ratio = settings.get_str("video.aspectOverride", "auto");

        let mut initial_stats = PlaybackStats::default();
        initial_stats.vo_name = "libmpv".into();
        initial_stats.gpu_api = "opengl".into();

        let engine = Arc::new(Self {
            mpv: SendMpvHandle(ctx),
            state: Arc::new(RwLock::new(initial_state)),
            stats: Arc::new(RwLock::new(initial_stats)),
            title_override: Arc::new(RwLock::new(String::new())),
            pending_start_sec: Arc::new(Mutex::new(-1.0)),
            pending_autoplay: Arc::new(Mutex::new(None)),
            external_sub_files: Arc::new(Mutex::new(HashMap::new())),
            raw_sub_order: Arc::new(Mutex::new(HashMap::new())),
            sub_sanitize_state: Arc::new(Mutex::new(HashMap::new())),
            running: Arc::new(AtomicBool::new(true)),
            event_thread: Mutex::new(None),
            db,
            settings,
            paths,
            events,
        });

        engine.observe_all_properties();
        engine.apply_settings();

        cleanup_temp_subs_dir(&engine.paths);

        let weak = Arc::downgrade(&engine);
        let handle = std::thread::Builder::new()
            .name("keplr-mpv-events".into())
            .spawn(move || {
                Self::event_loop(weak);
            })?;

        *engine.event_thread.lock().unwrap() = Some(handle);
        tracing::info!("libmpv initialized (API v{:x})", unsafe { mpv_client_api_version() });
        Ok(engine)
    }

    pub fn raw_handle(&self) -> *mut mpv_handle {
        self.mpv.0
    }

    pub fn shutdown(&self) {
        if self.running.swap(false, Ordering::SeqCst) {
            self.save_current_resume();
            unsafe { mpv_wakeup(self.mpv.0) };
            if let Some(handle) = self.event_thread.lock().unwrap().take() {
                let _ = handle.join();
            }
            unsafe { mpv_terminate_destroy(self.mpv.0) };
            self.clear_sanitized_sub_state();
            cleanup_temp_subs_dir(&self.paths);
        }
    }

    fn clear_sanitized_sub_state(&self) {
        if let Ok(mut map) = self.sub_sanitize_state.lock() {
            for (_, path_opt) in map.drain() {
                if let Some(p) = path_opt {
                    let _ = std::fs::remove_file(p);
                }
            }
        }
        if let Ok(mut ef) = self.external_sub_files.lock() {
            ef.clear();
        }
        if let Ok(mut ro) = self.raw_sub_order.lock() {
            ro.clear();
        }
    }

    fn observe(&self, id: ObsId, prop: &str, fmt: mpv_format) {
        if let Ok(c_prop) = CString::new(prop) {
            unsafe { mpv_observe_property(self.mpv.0, id as u64, c_prop.as_ptr(), fmt) };
        }
    }

    fn observe_all_properties(&self) {
        self.observe(ObsId::Pause, "pause", MPV_FORMAT_FLAG);
        self.observe(ObsId::CoreIdle, "core-idle", MPV_FORMAT_FLAG);
        self.observe(ObsId::TimePos, "time-pos", MPV_FORMAT_DOUBLE);
        self.observe(ObsId::Duration, "duration", MPV_FORMAT_DOUBLE);
        self.observe(ObsId::Seekable, "seekable", MPV_FORMAT_FLAG);
        self.observe(ObsId::Speed, "speed", MPV_FORMAT_DOUBLE);
        self.observe(ObsId::Volume, "volume", MPV_FORMAT_DOUBLE);
        self.observe(ObsId::Mute, "mute", MPV_FORMAT_FLAG);
        self.observe(ObsId::MediaTitle, "media-title", MPV_FORMAT_STRING);
        self.observe(ObsId::Path, "path", MPV_FORMAT_STRING);
        self.observe(ObsId::TrackList, "track-list", MPV_FORMAT_NODE);
        self.observe(ObsId::Aid, "aid", MPV_FORMAT_INT64);
        self.observe(ObsId::Sid, "sid", MPV_FORMAT_INT64);
        self.observe(ObsId::SubVisibility, "sub-visibility", MPV_FORMAT_FLAG);
        self.observe(ObsId::SubDelay, "sub-delay", MPV_FORMAT_DOUBLE);
        self.observe(ObsId::AudioDelay, "audio-delay", MPV_FORMAT_DOUBLE);
        self.observe(ObsId::AbLoopA, "ab-loop-a", MPV_FORMAT_DOUBLE);
        self.observe(ObsId::AbLoopB, "ab-loop-b", MPV_FORMAT_DOUBLE);
        self.observe(ObsId::VideoRotate, "video-rotate", MPV_FORMAT_INT64);
        self.observe(ObsId::VideoAspect, "video-aspect-override", MPV_FORMAT_STRING);
        self.observe(ObsId::Deinterlace, "deinterlace", MPV_FORMAT_STRING);
        self.observe(ObsId::EofReached, "eof-reached", MPV_FORMAT_FLAG);

        // Real telemetry stats
        self.observe(ObsId::VideoW, "video-params/w", MPV_FORMAT_INT64);
        self.observe(ObsId::VideoH, "video-params/h", MPV_FORMAT_INT64);
        self.observe(ObsId::VideoPixelFormat, "video-params/pixelformat", MPV_FORMAT_STRING);
        self.observe(ObsId::VideoBpp, "video-params/bpp", MPV_FORMAT_INT64);
        self.observe(ObsId::VideoColorMatrix, "video-params/colormatrix", MPV_FORMAT_STRING);
        self.observe(ObsId::VideoPrimaries, "video-params/primaries", MPV_FORMAT_STRING);
        self.observe(ObsId::VideoGamma, "video-params/gamma", MPV_FORMAT_STRING);
        self.observe(ObsId::VideoSigPeak, "video-params/sig-peak", MPV_FORMAT_DOUBLE);
        self.observe(ObsId::ContainerFps, "container-fps", MPV_FORMAT_DOUBLE);
        self.observe(ObsId::EstimatedVfFps, "estimated-vf-fps", MPV_FORMAT_DOUBLE);
        self.observe(ObsId::DisplayFps, "display-fps", MPV_FORMAT_DOUBLE);
        self.observe(ObsId::VideoCodec, "video-codec", MPV_FORMAT_STRING);
        self.observe(ObsId::AudioCodec, "audio-codec", MPV_FORMAT_STRING);
        self.observe(ObsId::VideoFormat, "video-format", MPV_FORMAT_STRING);
        self.observe(ObsId::VideoBitrate, "video-bitrate", MPV_FORMAT_DOUBLE);
        self.observe(ObsId::AudioBitrate, "audio-bitrate", MPV_FORMAT_DOUBLE);
        self.observe(ObsId::HwdecCurrent, "hwdec-current", MPV_FORMAT_STRING);
        self.observe(ObsId::CurrentVo, "current-vo", MPV_FORMAT_STRING);
        self.observe(ObsId::FrameDropCount, "frame-drop-count", MPV_FORMAT_INT64);
        self.observe(ObsId::DecoderFrameDropCount, "decoder-frame-drop-count", MPV_FORMAT_INT64);
        self.observe(ObsId::VoDelayedFrameCount, "vo-delayed-frame-count", MPV_FORMAT_INT64);
        self.observe(ObsId::EstimatedFrameCount, "estimated-frame-count", MPV_FORMAT_INT64);
        self.observe(ObsId::EstimatedFrameNumber, "estimated-frame-number", MPV_FORMAT_INT64);
        self.observe(ObsId::CacheBufferingState, "cache-buffering-state", MPV_FORMAT_DOUBLE);
        self.observe(ObsId::DemuxerCacheDuration, "demuxer-cache-duration", MPV_FORMAT_DOUBLE);
        self.observe(ObsId::DemuxerCacheState, "demuxer-cache-state", MPV_FORMAT_NODE);
        self.observe(ObsId::PausedForCache, "paused-for-cache", MPV_FORMAT_FLAG);
        self.observe(ObsId::AudioSampleRate, "audio-params/samplerate", MPV_FORMAT_INT64);
        self.observe(ObsId::AudioChannels, "audio-params/hr-channels", MPV_FORMAT_STRING);
        self.observe(ObsId::AudioFormat, "audio-params/format", MPV_FORMAT_STRING);
        self.observe(ObsId::FileFormat, "file-format", MPV_FORMAT_STRING);
        self.observe(ObsId::FileSize, "file-size", MPV_FORMAT_INT64);
    }

    fn event_loop(weak: std::sync::Weak<Self>) {
        let mut last_pos_emit = Instant::now();
        let mut last_stats_emit = Instant::now();
        let mut state_dirty = false;
        let mut stats_dirty = false;

        loop {
            let Some(engine) = weak.upgrade() else {
                break;
            };
            if !engine.running.load(Ordering::Relaxed) {
                break;
            }

            let ev_ptr = unsafe { mpv_wait_event(engine.mpv.0, 0.08) };
            if ev_ptr.is_null() {
                continue;
            }
            let ev = unsafe { &*ev_ptr };

            match ev.event_id {
                MPV_EVENT_NONE => {}
                MPV_EVENT_SHUTDOWN => break,
                MPV_EVENT_START_FILE => {
                    if let Ok(mut st) = engine.stats.write() {
                        st.reset_media();
                    }
                    if let Ok(mut pst) = engine.state.write() {
                        pst.eof_reached = false;
                    }
                    stats_dirty = true;
                }
                MPV_EVENT_FILE_LOADED => {
                    if let Some(autoplay) = engine.pending_autoplay.lock().unwrap().take() {
                        let _ = command_async(engine.mpv.0, &["set", "pause", if autoplay { "no" } else { "yes" }]);
                    }
                    let resume = *engine.pending_start_sec.lock().unwrap();
                    if resume > 0.5 {
                        let s = format!("{resume:.3}");
                        let _ = command_async(engine.mpv.0, &["seek", &s, "absolute+exact"]);
                        *engine.pending_start_sec.lock().unwrap() = -1.0;
                    }
                    let dur_now = get_property_f64(engine.mpv.0, "duration").unwrap_or(0.0).max(0.0);
                    let seekable_now = get_property_flag(engine.mpv.0, "seekable").unwrap_or(dur_now > 0.0);
                    let paused_now = get_property_flag(engine.mpv.0, "pause");
                    let raw_title = get_property_str(engine.mpv.0, "media-title").unwrap_or_default();
                    let raw_path = get_property_str(engine.mpv.0, "path").unwrap_or_default();
                    let ovr = engine.title_override.read().map(|g| g.clone()).unwrap_or_default();
                    if let Ok(mut st) = engine.state.write() {
                        if !raw_path.is_empty() {
                            st.current_path = normalize_media_input(&raw_path);
                            st.has_media = true;
                        }
                        if dur_now > 0.0 {
                            st.duration = dur_now;
                        }
                        st.seekable = seekable_now;
                        if let Some(p) = paused_now {
                            st.paused = p;
                        }
                        st.playing = st.has_media && !st.paused;
                        let cleaned_title = if !ovr.is_empty() {
                            ovr
                        } else if !raw_title.trim().is_empty() {
                            percent_decode(raw_title.trim())
                        } else {
                            display_title_from_source(&st.current_path)
                        };
                        if !cleaned_title.is_empty() {
                            st.media_title = cleaned_title;
                        }
                    }
                    engine.record_history_start();
                    engine.emit_state();
                    engine.emit_stats();
                }
                MPV_EVENT_SEEK | MPV_EVENT_PLAYBACK_RESTART => {
                    engine.emit_state();
                    last_pos_emit = Instant::now();
                    state_dirty = false;
                }
                MPV_EVENT_END_FILE => {
                    let end = unsafe { &*(ev.data as *const mpv_event_end_file) };
                    let finished_path = engine.state.read().map(|s| s.current_path.clone()).unwrap_or_default();
                    if end.reason == MPV_END_FILE_REASON_ERROR {
                        let err_msg = format!("Playback error: {}", error_to_string(end.error));
                        if let Ok(mut st) = engine.state.write() {
                            st.last_error = err_msg.clone();
                        }
                        engine.events.emit("playback://error", &err_msg);
                    } else if end.reason == MPV_END_FILE_REASON_EOF {
                        engine.save_resume_at(0.0);
                        engine.events.emit("playback://eof", &finished_path);
                    }
                    engine.emit_state();
                }
                MPV_EVENT_PROPERTY_CHANGE => {
                    let prop = unsafe { &*(ev.data as *const mpv_event_property) };
                    if let Some(id) = ObsId::from_u64(ev.reply_userdata) {
                        let (st_chg, stat_chg, immediate) = engine.handle_property(id, prop);
                        if immediate {
                            engine.emit_state();
                            state_dirty = false;
                            last_pos_emit = Instant::now();
                        } else if st_chg {
                            state_dirty = true;
                        }
                        if stat_chg {
                            stats_dirty = true;
                        }
                        if matches!(id, ObsId::TrackList | ObsId::Sid) {
                            engine.maybe_sanitize_active_subtitle();
                        }
                    }
                }
                _ => {}
            }

            // Flush throttled state & telemetry even when property changes arrive continuously (e.g. 60fps TimePos)
            if state_dirty && last_pos_emit.elapsed() >= Duration::from_millis(50) {
                engine.emit_state();
                last_pos_emit = Instant::now();
                state_dirty = false;
            }
            if stats_dirty && last_stats_emit.elapsed() >= Duration::from_millis(200) {
                engine.emit_stats();
                last_stats_emit = Instant::now();
                stats_dirty = false;
            }
        }
    }

    fn handle_property(&self, id: ObsId, prop: &mpv_event_property) -> (bool, bool, bool) {
        if prop.format == MPV_FORMAT_NONE || prop.data.is_null() {
            return (false, false, false);
        }

        let read_flag = || -> bool { unsafe { *(prop.data as *const c_int) != 0 } };
        let read_i64 = || -> i64 { unsafe { *(prop.data as *const i64) } };
        let read_f64 = || -> f64 { unsafe { *(prop.data as *const f64) } };
        let read_str = || -> String { unsafe { cstr_to_string(*(prop.data as *const *const std::os::raw::c_char)) } };

        match id {
            ObsId::Pause => {
                let p = read_flag();
                if let Ok(mut st) = self.state.write() {
                    st.paused = p;
                    st.playing = st.has_media && !p;
                }
                if p {
                    self.save_current_resume();
                }
                (true, false, true)
            }
            ObsId::CoreIdle => {
                if let Ok(mut st) = self.state.write() {
                    st.core_idle = read_flag();
                }
                (true, false, false)
            }
            ObsId::EofReached => {
                let eof = read_flag();
                let mut should_emit_eof = false;
                let mut finished_path = String::new();
                if let Ok(mut st) = self.state.write() {
                    if eof && !st.eof_reached && st.has_media && st.duration > 0.0 {
                        should_emit_eof = true;
                        finished_path = st.current_path.clone();
                    }
                    st.eof_reached = eof;
                }
                if should_emit_eof {
                    self.save_resume_at(0.0);
                    self.events.emit("playback://eof", &finished_path);
                }
                (true, false, true)
            }
            ObsId::TimePos => {
                if let Ok(mut st) = self.state.write() {
                    st.position = read_f64().max(0.0);
                }
                (true, false, false)
            }
            ObsId::Duration => {
                if let Ok(mut st) = self.state.write() {
                    st.duration = read_f64().max(0.0);
                }
                (true, false, true)
            }
            ObsId::Seekable => {
                if let Ok(mut st) = self.state.write() {
                    st.seekable = read_flag();
                }
                (true, false, true)
            }
            ObsId::Speed => {
                if let Ok(mut st) = self.state.write() {
                    st.speed = read_f64();
                }
                (true, false, true)
            }
            ObsId::Volume => {
                if let Ok(mut st) = self.state.write() {
                    st.volume = read_f64().round() as i64;
                }
                (true, false, true)
            }
            ObsId::Mute => {
                if let Ok(mut st) = self.state.write() {
                    st.muted = read_flag();
                }
                (true, false, true)
            }
            ObsId::MediaTitle => {
                let raw_t = read_str();
                let title = percent_decode(&raw_t);
                let ovr = self.title_override.read().map(|g| g.clone()).unwrap_or_default();
                if let Ok(mut st) = self.state.write() {
                    if !ovr.is_empty() {
                        st.media_title = ovr;
                    } else if !title.trim().is_empty() {
                        st.media_title = title;
                    }
                }
                (true, false, true)
            }
            ObsId::Path => {
                let raw_p = read_str();
                let path = normalize_media_input(&raw_p);
                if let Ok(mut st) = self.state.write() {
                    if !path.is_empty() {
                        st.current_path = path.clone();
                        st.has_media = true;
                        if st.media_title.is_empty() {
                            st.media_title = display_title_from_source(&path);
                        }
                    }
                    st.playing = st.has_media && !st.paused;
                }
                (true, false, true)
            }
            ObsId::TrackList => {
                let node = unsafe { &*(prop.data as *const mpv_node) };
                let json = unsafe { mpv_node_to_json(node) };
                let mut audio = Vec::new();
                let mut sub = Vec::new();
                let mut video = Vec::new();
                let mut active_aid = 0;
                let mut active_sid = 0;
                let mut active_sr = 0i64;
                let mut active_ch = String::new();
                let mut ext_files: HashMap<i64, String> = HashMap::new();
                if let Some(arr) = json.as_array() {
                    for item in arr {
                        let kind = item.get("type").and_then(|v| v.as_str()).unwrap_or("").to_string();
                        let id = item.get("id").and_then(|v| v.as_i64()).unwrap_or(0);
                        let selected = item.get("selected").and_then(|v| v.as_bool()).unwrap_or(false);
                        let external = item.get("external").and_then(|v| v.as_bool()).unwrap_or(false);
                        if kind == "sub" && external {
                            if let Some(ext_fn) = item.get("external-filename").and_then(|v| v.as_str()) {
                                ext_files.insert(id, ext_fn.to_string());
                            }
                        }
                        let tr = MediaTrack {
                            id,
                            kind: kind.clone(),
                            title: item.get("title").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                            lang: item.get("lang").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                            codec: item.get("codec").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                            selected,
                            external,
                            default_track: item.get("default").and_then(|v| v.as_bool()).unwrap_or(false),
                        };
                        match kind.as_str() {
                            "audio" => {
                                if selected {
                                    active_aid = id;
                                    active_sr = item.get("demux-samplerate").and_then(|v| v.as_i64()).unwrap_or(0);
                                    active_ch = item.get("demux-channels").and_then(|v| v.as_str()).unwrap_or("").to_string();
                                }
                                audio.push(tr);
                            }
                            "sub" => {
                                if selected { active_sid = id; }
                                sub.push(tr);
                            }
                            "video" => video.push(tr),
                            _ => {}
                        }
                    }
                }
                if active_sr > 0 || !active_ch.is_empty() {
                    if let Ok(mut s) = self.stats.write() {
                        if s.audio_sample_rate <= 0 && active_sr > 0 {
                            s.audio_sample_rate = active_sr;
                        }
                        if s.audio_channels.is_empty() && !active_ch.is_empty() {
                            s.audio_channels = active_ch;
                        }
                    }
                }
                let mut raw_order_map: HashMap<i64, usize> = HashMap::new();
                let mut embedded_idx = 0usize;
                for t in &sub {
                    if !t.external {
                        raw_order_map.insert(t.id, embedded_idx);
                        embedded_idx += 1;
                    }
                }
                if let Ok(mut ro) = self.raw_sub_order.lock() {
                    *ro = raw_order_map;
                }

                let cur_path = self.state.read().map(|st| st.current_path.clone()).unwrap_or_default();
                let mut replaced_orig_to_clean: Vec<(i64, i64)> = Vec::new();
                if !cur_path.is_empty() {
                    if let Ok(map) = self.sub_sanitize_state.lock() {
                        for ((p, orig_id), clean_opt) in map.iter() {
                            if p == &cur_path {
                                if let Some(clean_path) = clean_opt {
                                    let clean_str = clean_path.to_string_lossy();
                                    if let Some((&clean_id, _)) = ext_files
                                        .iter()
                                        .find(|(_, ef)| ef.eq_ignore_ascii_case(clean_str.as_ref()) || Path::new(ef) == clean_path.as_path())
                                    {
                                        replaced_orig_to_clean.push((*orig_id, clean_id));
                                    }
                                }
                            }
                        }
                    }
                }
                if !replaced_orig_to_clean.is_empty() {
                    let mut remove_clean_ids: Vec<i64> = Vec::with_capacity(replaced_orig_to_clean.len());
                    for (orig_id, clean_id) in replaced_orig_to_clean {
                        let orig_pos = sub.iter().position(|t| t.id == orig_id);
                        let clean_pos = sub.iter().position(|t| t.id == clean_id);
                        if let (Some(oi), Some(ci)) = (orig_pos, clean_pos) {
                            let orig_tr = sub[oi].clone();
                            let mut merged = sub[ci].clone();
                            if !orig_tr.title.is_empty() {
                                merged.title = orig_tr.title;
                            }
                            if !orig_tr.lang.is_empty() {
                                merged.lang = orig_tr.lang;
                            }
                            if !orig_tr.codec.is_empty() {
                                merged.codec = orig_tr.codec;
                            }
                            merged.default_track = orig_tr.default_track;
                            merged.external = orig_tr.external;
                            sub[oi] = merged;
                            remove_clean_ids.push(clean_id);
                        }
                    }
                    if !remove_clean_ids.is_empty() {
                        // Keep only the in-place merged slots (remove the appended tail copy)
                        let mut seen_clean: std::collections::HashSet<i64> = std::collections::HashSet::new();
                        sub.retain(|t| !remove_clean_ids.contains(&t.id) || seen_clean.insert(t.id));
                    }
                }

                if let Ok(mut ef) = self.external_sub_files.lock() {
                    *ef = ext_files;
                }
                if let Ok(mut st) = self.state.write() {
                    st.audio_tracks = audio;
                    st.subtitle_tracks = sub;
                    st.video_tracks = video;
                    st.active_audio_track = active_aid;
                    st.active_subtitle_track = active_sid;
                }
                (true, true, true)
            }
            ObsId::Aid => {
                if let Ok(mut st) = self.state.write() { st.active_audio_track = read_i64(); }
                (true, false, true)
            }
            ObsId::Sid => {
                if let Ok(mut st) = self.state.write() { st.active_subtitle_track = read_i64(); }
                (true, false, true)
            }
            ObsId::SubVisibility => {
                if let Ok(mut st) = self.state.write() { st.subtitles_visible = read_flag(); }
                (true, false, true)
            }
            ObsId::SubDelay => {
                if let Ok(mut st) = self.state.write() { st.subtitle_delay = read_f64(); }
                (true, false, true)
            }
            ObsId::AudioDelay => {
                if let Ok(mut st) = self.state.write() { st.audio_delay = read_f64(); }
                (true, false, true)
            }
            ObsId::AbLoopA => {
                if let Ok(mut st) = self.state.write() { st.ab_loop_a = read_f64(); }
                (true, false, true)
            }
            ObsId::AbLoopB => {
                if let Ok(mut st) = self.state.write() { st.ab_loop_b = read_f64(); }
                (true, false, true)
            }
            ObsId::VideoRotate => {
                if let Ok(mut st) = self.state.write() { st.rotation = read_i64(); }
                (true, false, true)
            }
            ObsId::VideoAspect => {
                if let Ok(mut st) = self.state.write() {
                    let s = read_str();
                    st.aspect_ratio = if s == "-1" || s.is_empty() { "auto".into() } else { s };
                }
                (true, false, true)
            }
            ObsId::Deinterlace => {
                if let Ok(mut st) = self.state.write() { st.deinterlace = read_str(); }
                (true, false, true)
            }
            // Stats
            ObsId::VideoW => { if let Ok(mut s) = self.stats.write() { s.video_width = read_i64(); } (false, true, false) }
            ObsId::VideoH => { if let Ok(mut s) = self.stats.write() { s.video_height = read_i64(); } (false, true, false) }
            ObsId::ContainerFps => { if let Ok(mut s) = self.stats.write() { s.source_fps = read_f64(); } (false, true, false) }
            ObsId::EstimatedVfFps => { if let Ok(mut s) = self.stats.write() { s.estimated_vf_fps = read_f64(); } (false, true, false) }
            ObsId::DisplayFps => { if let Ok(mut s) = self.stats.write() { s.display_fps = read_f64(); } (false, true, false) }
            ObsId::VideoCodec => { if let Ok(mut s) = self.stats.write() { s.video_codec = read_str(); } (false, true, false) }
            ObsId::AudioCodec => { if let Ok(mut s) = self.stats.write() { s.audio_codec = read_str(); } (false, true, false) }
            ObsId::VideoFormat => { if let Ok(mut s) = self.stats.write() { s.decoder_info = read_str(); } (false, true, false) }
            ObsId::VideoBitrate => { if let Ok(mut s) = self.stats.write() { s.video_bitrate_kbps = read_f64() / 1000.0; } (false, true, false) }
            ObsId::AudioBitrate => { if let Ok(mut s) = self.stats.write() { s.audio_bitrate_kbps = read_f64() / 1000.0; } (false, true, false) }
            ObsId::HwdecCurrent => {
                if let Ok(mut s) = self.stats.write() {
                    s.hwdec_current = read_str();
                    s.recompute_flags();
                }
                (false, true, false)
            }
            ObsId::CurrentVo => { if let Ok(mut s) = self.stats.write() { s.vo_name = read_str(); } (false, true, false) }
            ObsId::FrameDropCount => { if let Ok(mut s) = self.stats.write() { s.dropped_frames = read_i64(); } (false, true, false) }
            ObsId::DecoderFrameDropCount => { if let Ok(mut s) = self.stats.write() { s.decoder_dropped_frames = read_i64(); } (false, true, false) }
            ObsId::VoDelayedFrameCount => { if let Ok(mut s) = self.stats.write() { s.vo_delayed_frames = read_i64(); } (false, true, false) }
            ObsId::EstimatedFrameCount => { if let Ok(mut s) = self.stats.write() { s.total_frames = read_i64(); } (false, true, false) }
            ObsId::EstimatedFrameNumber => { if let Ok(mut s) = self.stats.write() { s.current_frame = read_i64(); } (false, true, false) }
            ObsId::VideoPixelFormat => { if let Ok(mut s) = self.stats.write() { s.pixel_format = read_str(); } (false, true, false) }
            ObsId::VideoBpp => { if let Ok(mut s) = self.stats.write() { s.video_bit_depth = read_i64(); } (false, true, false) }
            ObsId::VideoColorMatrix => { if let Ok(mut s) = self.stats.write() { s.color_matrix = read_str(); } (false, true, false) }
            ObsId::VideoPrimaries => {
                if let Ok(mut s) = self.stats.write() {
                    s.color_primaries = read_str();
                    s.recompute_flags();
                }
                (false, true, false)
            }
            ObsId::VideoGamma => {
                if let Ok(mut s) = self.stats.write() {
                    s.gamma = read_str();
                    s.recompute_flags();
                }
                (false, true, false)
            }
            ObsId::VideoSigPeak => {
                if let Ok(mut s) = self.stats.write() {
                    s.sig_peak = read_f64();
                    s.recompute_flags();
                }
                (false, true, false)
            }
            ObsId::CacheBufferingState => { if let Ok(mut s) = self.stats.write() { s.cache_buffering_pct = read_f64(); } (false, true, false) }
            ObsId::DemuxerCacheDuration => { if let Ok(mut s) = self.stats.write() { s.cache_duration_sec = read_f64(); } (false, true, false) }
            ObsId::DemuxerCacheState => {
                let node = unsafe { &*(prop.data as *const mpv_node) };
                let json = unsafe { mpv_node_to_json(node) };
                if let Some(bytes) = json.get("fw-bytes").and_then(|v| v.as_f64()) {
                    if let Ok(mut s) = self.stats.write() {
                        s.cache_used_mb = bytes / (1024.0 * 1024.0);
                    }
                }
                (false, true, false)
            }
            ObsId::PausedForCache => { if let Ok(mut s) = self.stats.write() { s.paused_for_cache = read_flag(); } (false, true, false) }
            ObsId::AudioSampleRate => { if let Ok(mut s) = self.stats.write() { s.audio_sample_rate = read_i64(); } (false, true, false) }
            ObsId::AudioChannels => { if let Ok(mut s) = self.stats.write() { s.audio_channels = read_str(); } (false, true, false) }
            ObsId::AudioFormat => { if let Ok(mut s) = self.stats.write() { s.audio_format = read_str(); } (false, true, false) }
            ObsId::FileFormat => { if let Ok(mut s) = self.stats.write() { s.container_format = read_str(); } (false, true, false) }
            ObsId::FileSize => { if let Ok(mut s) = self.stats.write() { s.file_size_bytes = read_i64(); } (false, true, false) }
        }
    }

    pub fn emit_state(&self) {
        if let Ok(st) = self.state.read() {
            self.events.emit("playback://state", &*st);
        }
    }

    pub fn emit_stats(&self) {
        if let Ok(st) = self.stats.read() {
            self.events.emit("playback://stats", &*st);
        }
    }

    pub fn state_snapshot(&self) -> PlaybackState {
        self.state.read().map(|g| g.clone()).unwrap_or_default()
    }

    pub fn stats_snapshot(&self) -> PlaybackStats {
        self.stats.read().map(|g| g.clone()).unwrap_or_default()
    }

    pub fn load_file(&self, path_or_url: &str, title_override: Option<String>, start_at_sec: Option<f64>) -> Result<()> {
        self.save_current_resume();
        let normalized = normalize_media_input(path_or_url);
        let trimmed = normalized.trim();
        if trimmed.is_empty() {
            anyhow::bail!("Empty media path or URL");
        }

        let ovr_clean = title_override.unwrap_or_default();
        if let Ok(mut ovr) = self.title_override.write() {
            *ovr = ovr_clean.clone();
        }

        let is_stream = trimmed.starts_with("http://")
            || trimmed.starts_with("https://")
            || trimmed.starts_with("rtsp://")
            || trimmed.starts_with("rtmp://")
            || trimmed.starts_with("udp://");

        let autoplay = self.settings.get_bool("playback.autoplay", true);
        let initial_title = if !ovr_clean.is_empty() {
            ovr_clean
        } else {
            display_title_from_source(trimmed)
        };

        if let Ok(mut st) = self.state.write() {
            st.last_error.clear();
            st.eof_reached = false;
            st.current_path = trimmed.to_string();
            st.media_title = initial_title;
            st.has_media = true;
            st.paused = !autoplay;
            st.playing = autoplay;
            st.position = 0.0;
            st.duration = 0.0;
            st.seekable = false;
            st.audio_tracks.clear();
            st.subtitle_tracks.clear();
            st.video_tracks.clear();
            st.active_audio_track = 0;
            st.active_subtitle_track = 0;
        }
        if let Ok(mut s) = self.stats.write() {
            s.reset_media();
        }

        let mut start = start_at_sec.unwrap_or(-1.0);
        if start < 0.0 && !is_stream && self.settings.get_bool("general.resumePlayback", true) {
            if let Some(pos) = self.lookup_resume_position(trimmed) {
                let min_sec = self.settings.get_f64("general.resumeMinSeconds", 10.0);
                if pos >= min_sec {
                    start = pos;
                }
            }
        }
        *self.pending_start_sec.lock().unwrap() = start;
        *self.pending_autoplay.lock().unwrap() = Some(autoplay);
        self.clear_sanitized_sub_state();

        command_async(self.mpv.0, &["set", "pause", if autoplay { "no" } else { "yes" }])
            .map_err(|e| anyhow::anyhow!(e))?;
        command_async(self.mpv.0, &["loadfile", trimmed, "replace"])
            .map_err(|e| anyhow::anyhow!(e))?;
        self.emit_state();
        self.emit_stats();
        Ok(())
    }

    pub fn play(&self) -> Result<()> {
        command_async(self.mpv.0, &["set", "pause", "no"]).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn pause(&self) -> Result<()> {
        command_async(self.mpv.0, &["set", "pause", "yes"]).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn toggle_pause(&self) -> Result<()> {
        command_async(self.mpv.0, &["cycle", "pause"]).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn stop(&self) -> Result<()> {
        self.save_current_resume();
        *self.pending_autoplay.lock().unwrap() = None;
        *self.pending_start_sec.lock().unwrap() = -1.0;
        command_async(self.mpv.0, &["stop"]).map_err(|e| anyhow::anyhow!(e))?;
        self.clear_sanitized_sub_state();
        if let Ok(mut st) = self.state.write() {
            st.has_media = false;
            st.playing = false;
            st.paused = true;
            st.eof_reached = false;
            st.seekable = false;
            st.current_path.clear();
            st.media_title.clear();
            st.position = 0.0;
            st.duration = 0.0;
            st.audio_tracks.clear();
            st.subtitle_tracks.clear();
            st.video_tracks.clear();
        }
        if let Ok(mut s) = self.stats.write() {
            s.reset_media();
        }
        self.emit_state();
        self.emit_stats();
        Ok(())
    }

    /// Exact absolute seeking for timeline dragging and clicking (both while playing and paused).
    pub fn seek_absolute(&self, seconds: f64) -> Result<()> {
        let clamped = if let Ok(st) = self.state.read() {
            if st.duration > 0.0 {
                seconds.clamp(0.0, st.duration)
            } else {
                seconds.max(0.0)
            }
        } else {
            seconds.max(0.0)
        };
        if let Ok(mut st) = self.state.write() {
            st.position = clamped;
            st.eof_reached = false;
        }
        let s = format!("{clamped:.3}");
        let res = command_async(self.mpv.0, &["seek", &s, "absolute+exact"]).map_err(|e| anyhow::anyhow!(e));
        self.emit_state();
        res
    }

    pub fn seek_relative(&self, delta: f64) -> Result<()> {
        let s = format!("{delta:.3}");
        command_async(self.mpv.0, &["seek", &s, "relative"]).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn frame_step_forward(&self) -> Result<()> {
        command_async(self.mpv.0, &["frame-step"]).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn frame_step_backward(&self) -> Result<()> {
        command_async(self.mpv.0, &["frame-back-step"]).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn set_speed(&self, speed: f64) -> Result<()> {
        let clamped = speed.clamp(0.1, 8.0);
        set_property_f64(self.mpv.0, "speed", clamped).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn set_volume(&self, vol: i64) -> Result<()> {
        let max_vol = self.settings.get_i64("audio.maxVolume", 150).max(100);
        let clamped = vol.clamp(0, max_vol);
        let _ = self.settings.set("audio.volume".into(), Value::Number(clamped.into()));
        set_property_f64(self.mpv.0, "volume", clamped as f64).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn set_muted(&self, muted: bool) -> Result<()> {
        set_property_flag(self.mpv.0, "mute", muted).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn toggle_mute(&self) -> Result<()> {
        let m = self.state.read().map(|s| s.muted).unwrap_or(false);
        self.set_muted(!m)
    }

    pub fn set_audio_track(&self, id: i64) -> Result<()> {
        set_property_i64(self.mpv.0, "aid", id).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn cycle_audio_track(&self) -> Result<()> {
        command_async(self.mpv.0, &["cycle", "audio"]).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn set_subtitle_track(&self, id: i64) -> Result<()> {
        set_property_i64(self.mpv.0, "sid", id).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn cycle_subtitle_track(&self) -> Result<()> {
        command_async(self.mpv.0, &["cycle", "sub"]).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn set_subtitles_visible(&self, visible: bool) -> Result<()> {
        set_property_flag(self.mpv.0, "sub-visibility", visible).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn add_external_subtitle(&self, path: &str) -> Result<()> {
        command_sync(self.mpv.0, &["sub-add", path, "select"]).map_err(|e| anyhow::anyhow!(e))
    }

    /// Background non-blocking check for bloated/corrupted SRT/ASS subtitle tracks (such as ASS vector
    /// drawings exported to SubRip without `\p1`) that would otherwise freeze libass rendering.
    pub fn maybe_sanitize_active_subtitle(self: &Arc<Self>) {
        let (media_path, active_sid, tracks) = match self.state.read() {
            Ok(st) => {
                if !st.has_media || st.active_subtitle_track <= 0 || st.current_path.is_empty() {
                    return;
                }
                (st.current_path.clone(), st.active_subtitle_track, st.subtitle_tracks.clone())
            }
            Err(_) => return,
        };

        let Some(active_tr) = tracks.iter().find(|t| t.id == active_sid).cloned() else {
            return;
        };
        let codec_lower = active_tr.codec.to_ascii_lowercase();
        let ext_file = self
            .external_sub_files
            .lock()
            .ok()
            .and_then(|m| m.get(&active_sid).cloned());

        let cache_dir = temp_subs_dir();
        if let Some(ref ef) = ext_file {
            if Path::new(ef).starts_with(&cache_dir) {
                return;
            }
        }

        let is_supported = matches!(codec_lower.as_str(), "subrip" | "srt" | "ass" | "ssa")
            || ext_file
                .as_deref()
                .and_then(|p| Path::new(p).extension().and_then(|e| e.to_str()))
                .map(|e| matches!(e.to_ascii_lowercase().as_str(), "srt" | "ass" | "ssa"))
                .unwrap_or(false);
        if !is_supported {
            return;
        }
        if !active_tr.external && !Path::new(&media_path).is_file() {
            return;
        }

        let key = (media_path.clone(), active_sid);
        if let Ok(mut map) = self.sub_sanitize_state.lock() {
            if let Some(cached) = map.get(&key) {
                if let Some(clean_path) = cached {
                    let clean_str = clean_path.to_string_lossy().into_owned();
                    let existing_id = self.external_sub_files.lock().ok().and_then(|ef| {
                        ef.iter()
                            .find(|(_, p)| p.eq_ignore_ascii_case(&clean_str))
                            .map(|(id, _)| *id)
                    });
                    if let Some(id) = existing_id {
                        let _ = set_property_i64(self.mpv.0, "sid", id);
                    } else {
                        let _ = command_async(self.mpv.0, &["sub-add", &clean_str, "select"]);
                    }
                }
                return;
            }
            // Mark in-flight (`None`) so duplicate TrackList/Sid events don't spawn parallel FFmpeg runs
            map.insert(key.clone(), None);
        } else {
            return;
        }

        let sub_order_idx = if ext_file.is_some() || active_tr.external {
            0usize
        } else if let Some(idx) = self.raw_sub_order.lock().ok().and_then(|m| m.get(&active_sid).copied()) {
            idx
        } else {
            tracks
                .iter()
                .take_while(|t| t.id != active_sid)
                .filter(|t| !t.external)
                .count()
        };

        let orig_title = active_tr.title.clone();
        let orig_lang = active_tr.lang.clone();
        let strip_ass = self.settings.get_str("subtitles.assOverride", "strip") == "strip";
        let ffmpeg_cfg = self.settings.get_str("advanced.ffmpegPath", "");
        let weak = Arc::downgrade(self);
        let _ = std::thread::Builder::new()
            .name("keplr-sub-sanitize".into())
            .spawn(move || {
                let Some(engine) = weak.upgrade() else { return };
                let res = if let Some(ref ef) = ext_file {
                    prepare_sanitized_external_subtitle(ef, &codec_lower, strip_ass, &engine.paths)
                } else {
                    prepare_sanitized_subtitle(
                        &media_path,
                        sub_order_idx,
                        &codec_lower,
                        strip_ass,
                        &ffmpeg_cfg,
                        &engine.paths,
                    )
                };

                if let Ok(Some(clean_path)) = res {
                    let clean_str = clean_path.to_string_lossy().into_owned();
                    if let Ok(mut map) = engine.sub_sanitize_state.lock() {
                        map.insert(key, Some(clean_path));
                    }
                    let still_on_same = engine
                        .state
                        .read()
                        .map(|st| {
                            st.has_media
                                && st.current_path == media_path
                                && st.active_subtitle_track == active_sid
                        })
                        .unwrap_or(false);
                    if still_on_same {
                        let existing_id = engine.external_sub_files.lock().ok().and_then(|ef| {
                            ef.iter()
                                .find(|(_, p)| p.eq_ignore_ascii_case(&clean_str))
                                .map(|(id, _)| *id)
                        });
                        if let Some(id) = existing_id {
                            let _ = set_property_i64(engine.mpv.0, "sid", id);
                        } else {
                            let mut args = vec!["sub-add", &clean_str, "select"];
                            if !orig_title.is_empty() {
                                args.push(&orig_title);
                                if !orig_lang.is_empty() {
                                    args.push(&orig_lang);
                                }
                            } else if !orig_lang.is_empty() {
                                args.push("");
                                args.push(&orig_lang);
                            }
                            let _ = command_async(engine.mpv.0, &args);
                        }
                        engine.show_osd("Optimized heavy subtitle track", 2000);
                    }
                }
            });
    }

    pub fn set_subtitle_delay(&self, sec: f64) -> Result<()> {
        set_property_f64(self.mpv.0, "sub-delay", sec).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn set_audio_delay(&self, sec: f64) -> Result<()> {
        set_property_f64(self.mpv.0, "audio-delay", sec).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn toggle_ab_loop(&self) -> Result<()> {
        command_async(self.mpv.0, &["ab-loop"]).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn set_ab_loop(&self, a: Option<f64>, b: Option<f64>) -> Result<()> {
        if let Some(va) = a {
            if va >= 0.0 {
                let _ = set_property_f64(self.mpv.0, "ab-loop-a", va);
            } else {
                let _ = set_property_str(self.mpv.0, "ab-loop-a", "no");
            }
        }
        if let Some(vb) = b {
            if vb >= 0.0 {
                let _ = set_property_f64(self.mpv.0, "ab-loop-b", vb);
            } else {
                let _ = set_property_str(self.mpv.0, "ab-loop-b", "no");
            }
        }
        Ok(())
    }

    pub fn set_rotation(&self, deg: i64) -> Result<()> {
        let norm = ((deg % 360) + 360) % 360;
        set_property_i64(self.mpv.0, "video-rotate", norm).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn set_aspect_ratio(&self, aspect: &str) -> Result<()> {
        let val = if aspect == "auto" || aspect.is_empty() { "-1" } else { aspect };
        set_property_str(self.mpv.0, "video-aspect-override", val).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn set_crop(&self, crop: &str) -> Result<()> {
        let val = if crop.trim().is_empty() || crop == "none" { "" } else { crop.trim() };
        if let Ok(mut st) = self.state.write() {
            st.crop = val.to_string();
        }
        if val.is_empty() {
            set_property_str(self.mpv.0, "vf", "").map_err(|e| anyhow::anyhow!(e))
        } else {
            let vf = format!("crop={val}");
            set_property_str(self.mpv.0, "vf", &vf).map_err(|e| anyhow::anyhow!(e))
        }
    }

    pub fn set_deinterlace(&self, mode: &str) -> Result<()> {
        set_property_str(self.mpv.0, "deinterlace", mode).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn set_video_filter(&self, vf: &str) -> Result<()> {
        set_property_str(self.mpv.0, "vf", vf).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn set_audio_filter(&self, af: &str) -> Result<()> {
        set_property_str(self.mpv.0, "af", af).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn take_screenshot(&self, include_subs: bool) -> Result<String> {
        let dir_cfg = self.settings.get_str("video.screenshotDir", "");
        let dir = if dir_cfg.is_empty() {
            self.paths.screenshots_dir.clone()
        } else {
            PathBuf::from(dir_cfg)
        };
        let _ = std::fs::create_dir_all(&dir);
        let fmt = self.settings.get_str("video.screenshotFormat", "png");
        let ts = Utc::now().format("%Y%m%d_%H%M%S_%3f");
        let file_path = dir.join(format!("keplr_shot_{ts}.{fmt}"));
        let path_str = file_path.to_string_lossy().into_owned();
        let mode = if include_subs { "subtitles" } else { "video" };
        command_sync(self.mpv.0, &["screenshot-to-file", &path_str, mode])
            .map_err(|e| anyhow::anyhow!(e))?;
        self.show_osd(&format!("Screenshot saved: {}", file_path.file_name().unwrap_or_default().to_string_lossy()), 2000);
        Ok(path_str)
    }

    pub fn show_osd(&self, text: &str, duration_ms: i64) {
        if !self.settings.get_bool("general.osdMessages", true) {
            return;
        }
        let d = duration_ms.to_string();
        let _ = command_async(self.mpv.0, &["show-text", text, &d]);
    }

    pub fn set_mpv_property(&self, name: &str, val: &str) -> Result<()> {
        if name == "sub-scale" {
            let parsed = val.trim().trim_end_matches('%').parse::<f64>().unwrap_or(1.0);
            return mpv_set_sub_scale_clamped(self.mpv.0, parsed).map_err(|e| anyhow::anyhow!(e));
        }
        if name == "sub-font-size" {
            let parsed = val.trim().parse::<f64>().unwrap_or(42.0);
            return mpv_set_sub_font_size_clamped(self.mpv.0, parsed).map_err(|e| anyhow::anyhow!(e));
        }
        if name == "sub-font" {
            let font = if val.trim().is_empty() { "Segoe UI" } else { val.trim() };
            return set_property_str(self.mpv.0, "sub-font", font).map_err(|e| anyhow::anyhow!(e));
        }
        set_property_str(self.mpv.0, name, val).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn get_mpv_property(&self, name: &str) -> Option<String> {
        get_property_str(self.mpv.0, name)
    }

    pub fn run_mpv_command(&self, args: Vec<String>) -> Result<()> {
        let refs: Vec<&str> = args.iter().map(String::as_str).collect();
        command_sync(self.mpv.0, &refs).map_err(|e| anyhow::anyhow!(e))
    }

    pub fn apply_settings(&self) {
        let _ = set_property_str(self.mpv.0, "hwdec", &self.settings.get_str("playback.hwdec", "auto-safe"));
        let _ = set_property_str(self.mpv.0, "video-sync", &self.settings.get_str("playback.videoSync", "audio"));
        let _ = set_property_str(self.mpv.0, "deinterlace", &self.settings.get_str("video.deinterlace", "auto"));
        let _ = set_property_str(self.mpv.0, "d3d11-exclusive-fs", "no");
        let hdr_passthrough = self.settings.get_bool("video.hdrPassthrough", false);
        let _ = set_property_str(self.mpv.0, "target-colorspace-hint", if hdr_passthrough { "yes" } else { "no" });
        let tm = self.settings.get_str("video.toneMappingAlgo", "spline");
        let norm_tm = if tm.is_empty() || tm == "bt.2446a" { "spline" } else { tm.as_str() };
        let _ = set_property_str(self.mpv.0, "tone-mapping", norm_tm);
        let _ = set_property_str(self.mpv.0, "hdr-compute-peak", "auto");
        let _ = set_property_str(self.mpv.0, "gamut-mapping-mode", "perceptual");
        let _ = set_property_f64(self.mpv.0, "volume", self.settings.get_i64("audio.volume", 85) as f64);
        let _ = set_property_i64(self.mpv.0, "volume-max", self.settings.get_i64("audio.maxVolume", 150));

        // Subtitles (universal cinema sizing: 42px virtual base + 1.0x scale + ASS 'scale' override)
        let auto_sub = if self.settings.get_bool("subtitles.autoLoad", true) { "fuzzy" } else { "no" };
        let _ = set_property_str(self.mpv.0, "sub-auto", auto_sub);
        let _ = set_property_str(self.mpv.0, "slang", &self.settings.get_str("subtitles.preferredLangs", "eng,en"));
        let _ = set_property_str(self.mpv.0, "sub-codepage", "UTF-8");
        let font_raw = self.settings.get_str("subtitles.fontFamily", "Segoe UI");
        let font = if font_raw.trim().is_empty() { "Segoe UI" } else { font_raw.trim() };
        let _ = set_property_str(self.mpv.0, "sub-font", font);
        let font_size = normalize_sub_font_size(self.settings.get_f64("subtitles.fontSize", 42.0));
        let _ = mpv_set_sub_font_size_clamped(self.mpv.0, font_size);
        let sub_scale = if let Some(pct) = self.settings.get("subtitles.scalePercent").and_then(|v| v.as_f64()) {
            sub_scale_from_percent(pct)
        } else {
            normalize_sub_scale(self.settings.get_f64("subtitles.scale", 1.0))
        };
        let _ = mpv_set_sub_scale_clamped(self.mpv.0, sub_scale);
        let _ = set_property_str(self.mpv.0, "sub-scale-by-window", "yes");
        let _ = set_property_str(self.mpv.0, "sub-ass-scale-with-window", "no");
        let ass_override = self.settings.get_str("subtitles.assOverride", "strip");
        let norm_ass = match ass_override.as_str() {
            "no" | "scale" | "force" | "yes" | "strip" => ass_override.as_str(),
            _ => "strip",
        };
        let _ = set_property_str(self.mpv.0, "sub-ass-override", norm_ass);
        let _ = set_property_str(self.mpv.0, "sub-ass-force-margins", "yes");
        let _ = set_property_f64(self.mpv.0, "sub-border-size", self.settings.get_f64("subtitles.borderSize", 2.0).clamp(0.0, 5.0));
        let _ = set_property_f64(self.mpv.0, "sub-shadow-offset", 1.0);
        let _ = set_property_i64(self.mpv.0, "sub-margin-y", 28);
        let _ = set_property_str(self.mpv.0, "sub-use-margins", "yes");
        let _ = set_property_str(self.mpv.0, "sub-align-x", "center");
        let _ = set_property_str(self.mpv.0, "sub-align-y", "bottom");
        let _ = set_property_f64(self.mpv.0, "osd-scale", 0.65);
        let _ = set_property_f64(self.mpv.0, "osd-font-size", 20.0);
        let _ = set_property_str(self.mpv.0, "sub-color", &self.settings.get_str("subtitles.color", "#FFFFFFFF"));

        // Streaming / network
        let _ = set_property_str(self.mpv.0, "user-agent", &self.settings.get_str("streaming.userAgent", "Keplr/1.0"));
        let _ = set_property_i64(self.mpv.0, "network-timeout", self.settings.get_i64("streaming.timeoutSec", 15));
        let _ = set_property_f64(self.mpv.0, "cache-secs", self.settings.get_f64("streaming.cacheSecs", 30.0));
        let max_mb = self.settings.get_i64("streaming.demuxerMaxBytesMb", 150).max(10);
        let _ = set_property_str(self.mpv.0, "demuxer-max-bytes", &format!("{max_mb}MiB"));

        // Screenshots
        let shot_dir = self.settings.get_str("video.screenshotDir", "");
        let resolved_shot = if shot_dir.is_empty() {
            self.paths.screenshots_dir.to_string_lossy().into_owned()
        } else {
            shot_dir
        };
        let _ = set_property_str(self.mpv.0, "screenshot-directory", &resolved_shot);
        let _ = set_property_str(self.mpv.0, "screenshot-format", &self.settings.get_str("video.screenshotFormat", "png"));

        // Extra user MPV options (key=value per line)
        let extra = self.settings.get_str("advanced.mpvExtraOptions", "");
        for line in extra.lines() {
            let trimmed = line.trim();
            if trimmed.is_empty() || trimmed.starts_with('#') {
                continue;
            }
            if let Some((k, v)) = trimmed.split_once('=') {
                let _ = set_property_str(self.mpv.0, k.trim(), v.trim());
            }
        }
    }

    fn record_history_start(&self) {
        let (path, title, dur) = match self.state.read() {
            Ok(s) => (s.current_path.clone(), s.media_title.clone(), s.duration),
            Err(_) => return,
        };
        if path.is_empty() {
            return;
        }
        let now = Utc::now().timestamp();
        let _ = self.db.with_write(|conn| {
            conn.execute(
                "INSERT INTO playback_history(media_path, title, position_sec, duration_sec, last_played_at, play_count)
                 VALUES (?1, ?2, 0, ?3, ?4, 1)
                 ON CONFLICT(media_path) DO UPDATE SET
                   title = CASE WHEN excluded.title != '' THEN excluded.title ELSE playback_history.title END,
                   duration_sec = CASE WHEN excluded.duration_sec > 0 THEN excluded.duration_sec ELSE playback_history.duration_sec END,
                   last_played_at = excluded.last_played_at,
                   play_count = playback_history.play_count + 1",
                params![path, title, dur, now],
            )?;
            Ok(())
        });
    }

    fn save_current_resume(&self) {
        let pos = self.state.read().map(|s| s.position).unwrap_or(0.0);
        self.save_resume_at(pos);
    }

    fn save_resume_at(&self, pos: f64) {
        let (path, dur) = match self.state.read() {
            Ok(s) => (s.current_path.clone(), s.duration),
            Err(_) => return,
        };
        if path.is_empty() {
            return;
        }
        let now = Utc::now().timestamp();
        let _ = self.db.with_write(|conn| {
            conn.execute(
                "UPDATE playback_history SET position_sec = ?1, duration_sec = CASE WHEN ?2 > 0 THEN ?2 ELSE duration_sec END, last_played_at = ?3 WHERE media_path = ?4",
                params![pos, dur, now, path],
            )?;
            Ok(())
        });
    }

    fn lookup_resume_position(&self, path: &str) -> Option<f64> {
        self.db
            .with_read(|conn| {
                let mut stmt = conn.prepare("SELECT position_sec, duration_sec FROM playback_history WHERE media_path = ?1")?;
                let res = stmt.query_row(params![path], |row| {
                    let pos: f64 = row.get(0)?;
                    let dur: f64 = row.get(1)?;
                    Ok((pos, dur))
                });
                match res {
                    Ok((pos, dur)) => {
                        if dur > 0.0 && pos > dur - 10.0 {
                            Ok(None)
                        } else {
                            Ok(Some(pos))
                        }
                    }
                    Err(_) => Ok(None),
                }
            })
            .ok()
            .flatten()
    }

    pub fn recent_history(&self, limit: i64) -> Vec<HistoryEntry> {
        self.db
            .with_read(|conn| {
                let mut stmt = conn.prepare(
                    "SELECT media_path, title, position_sec, duration_sec, last_played_at, play_count
                     FROM playback_history ORDER BY last_played_at DESC LIMIT ?1",
                )?;
                let rows = stmt.query_map(params![limit], |row| {
                    Ok(HistoryEntry {
                        media_path: row.get(0)?,
                        title: row.get(1)?,
                        position_sec: row.get(2)?,
                        duration_sec: row.get(3)?,
                        last_played_at: row.get(4)?,
                        play_count: row.get(5)?,
                    })
                })?;
                Ok(rows.filter_map(Result::ok).collect())
            })
            .unwrap_or_default()
    }

    pub fn clear_history(&self) -> Result<()> {
        self.db.with_write(|conn| {
            conn.execute("DELETE FROM playback_history", [])?;
            Ok(())
        })
    }
}
