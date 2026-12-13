use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub enum RecordingMode {
    LocalLosslessCopy,
    LocalReencode,
    StreamRemux,
    LiveStreamCapture,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClipRequest {
    pub mode: RecordingMode,
    pub source: String,
    pub output_path: String,
    pub start_sec: Option<f64>,
    pub end_sec: Option<f64>,
    pub format: String,       // mp4 | mkv | webm | ts
    pub video_codec: String,  // libx264 | libx265 | libvpx-vp9
    pub audio_codec: String,  // aac | copy | libopus
    pub crf: u32,
    pub user_agent: Option<String>,
}

/// Pure function building FFmpeg CLI args for all 4 recording/clipping modes.
/// Separated for deterministic unit testing and explicit precision warnings.
pub fn build_ffmpeg_args(req: &ClipRequest) -> anyhow::Result<Vec<String>> {
    if req.source.trim().is_empty() {
        anyhow::bail!("Empty source media path or URL");
    }
    if req.output_path.trim().is_empty() {
        anyhow::bail!("Empty output file path");
    }

    let mut args = vec![
        "-y".to_string(),
        "-hide_banner".to_string(),
        "-loglevel".to_string(),
        "error".to_string(),
        "-progress".to_string(),
        "pipe:1".to_string(),
    ];

    match req.mode {
        RecordingMode::LocalLosslessCopy => {
            if let Some(s) = req.start_sec.filter(|v| *v >= 0.0) {
                args.push("-ss".into());
                args.push(format!("{s:.3}"));
            }
            if let (Some(s), Some(e)) = (req.start_sec, req.end_sec) {
                if e > s {
                    args.push("-t".into());
                    args.push(format!("{:.3}", e - s));
                }
            }
            args.push("-i".into());
            args.push(req.source.clone());
            args.extend([
                "-map".into(),
                "0".into(),
                "-c".into(),
                "copy".into(),
                "-avoid_negative_ts".into(),
                "make_zero".into(),
            ]);
            if req.format.eq_ignore_ascii_case("mp4") {
                args.extend(["-movflags".into(), "+faststart".into()]);
            }
            args.push(req.output_path.clone());
        }
        RecordingMode::LocalReencode => {
            if let Some(s) = req.start_sec.filter(|v| *v >= 0.0) {
                args.push("-ss".into());
                args.push(format!("{s:.3}"));
            }
            args.push("-i".into());
            args.push(req.source.clone());
            if let (Some(s), Some(e)) = (req.start_sec, req.end_sec) {
                if e > s {
                    args.push("-t".into());
                    args.push(format!("{:.3}", e - s));
                }
            }
            let vc = if req.video_codec.is_empty() { "libx264" } else { &req.video_codec };
            let ac = if req.audio_codec.is_empty() { "aac" } else { &req.audio_codec };
            args.extend([
                "-c:v".into(),
                vc.to_string(),
                "-crf".into(),
                req.crf.clamp(0, 51).to_string(),
                "-preset".into(),
                "medium".into(),
                "-c:a".into(),
                ac.to_string(),
            ]);
            if req.format.eq_ignore_ascii_case("mp4") {
                args.extend(["-movflags".into(), "+faststart".into()]);
            }
            args.push(req.output_path.clone());
        }
        RecordingMode::StreamRemux => {
            args.push("-i".into());
            args.push(req.source.clone());
            args.extend(["-map".into(), "0".into(), "-c".into(), "copy".into()]);
            args.push(req.output_path.clone());
        }
        RecordingMode::LiveStreamCapture => {
            if let Some(ua) = &req.user_agent {
                if !ua.trim().is_empty() {
                    args.extend(["-user_agent".into(), ua.clone()]);
                }
            }
            if req.source.starts_with("http://") || req.source.starts_with("https://") {
                args.extend([
                    "-reconnect".into(),
                    "1".into(),
                    "-reconnect_streamed".into(),
                    "1".into(),
                    "-reconnect_delay_max".into(),
                    "5".into(),
                ]);
            }
            args.push("-i".into());
            args.push(req.source.clone());
            args.extend(["-c".into(), "copy".into()]);
            if req.format.eq_ignore_ascii_case("mp4") {
                args.extend(["-movflags".into(), "+frag_keyframe+empty_moov".into()]);
            }
            args.push(req.output_path.clone());
        }
    }

    Ok(args)
}

pub fn precision_advisory(mode: RecordingMode) -> &'static str {
    match mode {
        RecordingMode::LocalLosslessCopy => {
            "Lossless stream-copy snaps start cuts to the nearest preceding keyframe (GOP boundary) for instant zero-quality-loss extraction. Switch to Re-encode for frame-accurate cuts."
        }
        RecordingMode::LocalReencode => {
            "Re-encoding provides frame-accurate start/end cuts at the selected timestamps."
        }
        RecordingMode::StreamRemux => {
            "Remuxes the existing media stream into a new container without decoding or re-encoding."
        }
        RecordingMode::LiveStreamCapture => {
            "Captures live stream packets directly to disk using stream copy; playback remains unaffected."
        }
    }
}
