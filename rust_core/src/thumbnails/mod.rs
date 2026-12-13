use crate::app::paths::AppPaths;
use crate::settings::SettingsStore;
use crate::utils::ffmpeg::resolve_binary;
use anyhow::Result;
use sha2::{Digest, Sha256};
use std::path::PathBuf;
use std::process::Stdio;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use tokio::process::Command;
use tokio::sync::Semaphore;

#[derive(Clone)]
pub struct ThumbnailService {
    paths: AppPaths,
    settings: SettingsStore,
    limiter: Arc<Semaphore>,
    generation: Arc<AtomicU64>,
}

impl ThumbnailService {
    pub fn new(paths: AppPaths, settings: SettingsStore) -> Self {
        Self {
            paths,
            settings,
            limiter: Arc::new(Semaphore::new(2)), // bounded concurrency for low CPU load
            generation: Arc::new(AtomicU64::new(1)),
        }
    }

    pub fn invalidate_pending(&self) {
        self.generation.fetch_add(1, Ordering::SeqCst);
    }

    fn cache_path(&self, source: &str, bucket_sec: i64) -> PathBuf {
        let mut hasher = Sha256::new();
        hasher.update(source.as_bytes());
        hasher.update(b":");
        hasher.update(bucket_sec.to_le_bytes());
        let hash = hex::encode(hasher.finalize());
        self.paths.thumbnail_cache_dir.join(format!("{hash}.jpg"))
    }

    pub async fn get_or_generate(&self, source: String, timestamp_sec: f64) -> Result<String> {
        if !self.settings.get_bool("advanced.thumbnailPreviewEnabled", true) {
            anyhow::bail!("Thumbnail previews disabled");
        }
        if source.trim().is_empty()
            || source.starts_with("http://")
            || source.starts_with("https://")
            || source.starts_with("rtsp://")
        {
            anyhow::bail!("Thumbnail seek preview available for local files");
        }

        let bucket = (timestamp_sec.max(0.0).round() as i64 / 2) * 2;
        let out_path = self.cache_path(&source, bucket);
        if out_path.exists() {
            return Ok(out_path.to_string_lossy().into_owned());
        }

        let my_gen = self.generation.load(Ordering::Relaxed);
        let _permit = self.limiter.acquire().await?;
        if self.generation.load(Ordering::Relaxed) != my_gen {
            anyhow::bail!("Cancelled stale thumbnail request");
        }
        if out_path.exists() {
            return Ok(out_path.to_string_lossy().into_owned());
        }

        let ffmpeg_cfg = self.settings.get_str("advanced.ffmpegPath", "");
        let ffmpeg = resolve_binary(&ffmpeg_cfg, &self.paths.app_dir, "ffmpeg")
            .ok_or_else(|| anyhow::anyhow!("FFmpeg not found"))?;

        let tmp = out_path.with_extension("jpg.tmp");
        let mut cmd = Command::new(&ffmpeg);
        cmd.args([
            "-y",
            "-hide_banner",
            "-loglevel",
            "error",
            "-ss",
            &format!("{bucket}"),
            "-i",
            &source,
            "-frames:v",
            "1",
            "-vf",
            "scale=320:-2",
            "-q:v",
            "5",
            "-f",
            "image2",
            &tmp.to_string_lossy(),
        ])
        .stdout(Stdio::null())
        .stderr(Stdio::null());

        #[cfg(windows)]
        {
            const CREATE_NO_WINDOW: u32 = 0x08000000;
            cmd.creation_flags(CREATE_NO_WINDOW);
        }

        let status = tokio::time::timeout(std::time::Duration::from_secs(6), cmd.status()).await??;
        if status.success() && tmp.exists() {
            let _ = std::fs::rename(&tmp, &out_path);
            return Ok(out_path.to_string_lossy().into_owned());
        }
        let _ = std::fs::remove_file(&tmp);
        anyhow::bail!("Thumbnail extraction failed")
    }
}
