use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct MediaTrack {
    pub id: i64,
    pub kind: String, // video | audio | sub
    pub title: String,
    pub lang: String,
    pub codec: String,
    pub selected: bool,
    pub external: bool,
    pub default_track: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlaybackState {
    pub has_media: bool,
    pub playing: bool,
    pub paused: bool,
    pub core_idle: bool,
    pub eof_reached: bool,
    pub seekable: bool,
    pub position: f64,
    pub duration: f64,
    pub speed: f64,
    pub volume: i64,
    pub muted: bool,
    pub media_title: String,
    pub current_path: String,
    pub audio_tracks: Vec<MediaTrack>,
    pub subtitle_tracks: Vec<MediaTrack>,
    pub video_tracks: Vec<MediaTrack>,
    pub active_audio_track: i64,
    pub active_subtitle_track: i64,
    pub subtitles_visible: bool,
    pub ab_loop_a: f64,
    pub ab_loop_b: f64,
    pub rotation: i64,
    pub aspect_ratio: String,
    pub crop: String,
    pub deinterlace: String,
    pub subtitle_delay: f64,
    pub audio_delay: f64,
    pub last_error: String,
}

impl Default for PlaybackState {
    fn default() -> Self {
        Self {
            has_media: false,
            playing: false,
            paused: true,
            core_idle: true,
            eof_reached: false,
            seekable: false,
            position: 0.0,
            duration: 0.0,
            speed: 1.0,
            volume: 85,
            muted: false,
            media_title: String::new(),
            current_path: String::new(),
            audio_tracks: Vec::new(),
            subtitle_tracks: Vec::new(),
            video_tracks: Vec::new(),
            active_audio_track: 0,
            active_subtitle_track: 0,
            subtitles_visible: true,
            ab_loop_a: -1.0,
            ab_loop_b: -1.0,
            rotation: 0,
            aspect_ratio: "auto".into(),
            crop: String::new(),
            deinterlace: "auto".into(),
            subtitle_delay: 0.0,
            audio_delay: 0.0,
            last_error: String::new(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct PlaybackStats {
    pub container_format: String,
    pub file_size_bytes: i64,
    pub video_width: i64,
    pub video_height: i64,
    pub source_fps: f64,
    pub estimated_vf_fps: f64,
    pub display_fps: f64,
    pub video_codec: String,
    pub audio_codec: String,
    pub video_bitrate_kbps: f64,
    pub audio_bitrate_kbps: f64,
    pub decoder_info: String,
    pub hwdec_current: String,
    pub hardware_accelerated: bool,
    pub dropped_frames: i64,
    pub decoder_dropped_frames: i64,
    pub vo_delayed_frames: i64,
    pub total_frames: i64,
    pub current_frame: i64,
    pub vo_name: String,
    pub gpu_api: String,
    pub pixel_format: String,
    pub video_bit_depth: i64,
    pub color_matrix: String,
    pub color_primaries: String,
    pub gamma: String,
    pub sig_peak: f64,
    pub is_hdr: bool,
    pub cache_buffering_pct: f64,
    pub cache_duration_sec: f64,
    pub cache_used_mb: f64,
    pub paused_for_cache: bool,
    pub audio_sample_rate: i64,
    pub audio_channels: String,
    pub audio_format: String,
}

impl PlaybackStats {
    pub fn reset_media(&mut self) {
        let vo = std::mem::take(&mut self.vo_name);
        let gpu = std::mem::take(&mut self.gpu_api);
        *self = Self::default();
        self.vo_name = vo;
        self.gpu_api = gpu;
    }

    pub fn recompute_flags(&mut self) {
        self.hardware_accelerated = !self.hwdec_current.is_empty() && self.hwdec_current != "no";
        self.is_hdr = self.gamma == "pq"
            || self.gamma == "hlg"
            || self.color_primaries == "bt.2020"
            || self.sig_peak > 1.05;
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HistoryEntry {
    pub media_path: String,
    pub title: String,
    pub position_sec: f64,
    pub duration_sec: f64,
    pub last_played_at: i64,
    pub play_count: i64,
}
