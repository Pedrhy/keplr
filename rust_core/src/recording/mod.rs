use crate::app::paths::AppPaths;
use crate::clipping::{build_ffmpeg_args, ClipRequest, RecordingMode};
use crate::events::EventBus;
use crate::settings::SettingsStore;
use crate::utils::ffmpeg::resolve_binary;
use anyhow::Result;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::path::PathBuf;
use std::process::Stdio;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, RwLock};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::process::Command;
use tokio::runtime::Handle;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RecordingJobInfo {
    pub id: u64,
    pub mode: RecordingMode,
    pub source: String,
    pub output_path: String,
    pub status: String, // running | completed | cancelled | failed
    pub progress_pct: f64,
    pub out_time_sec: f64,
    pub total_duration_sec: f64,
    pub speed: String,
    pub bytes_written: u64,
    pub error: String,
}

struct ActiveJob {
    info: RecordingJobInfo,
    cancel: Arc<AtomicBool>,
}

#[derive(Clone)]
pub struct RecordingManager {
    next_id: Arc<AtomicU64>,
    jobs: Arc<RwLock<HashMap<u64, ActiveJob>>>,
    settings: SettingsStore,
    paths: AppPaths,
    events: EventBus,
    rt: Handle,
}

impl RecordingManager {
    pub fn new(events: EventBus, rt: Handle, settings: SettingsStore, paths: AppPaths) -> Self {
        Self {
            next_id: Arc::new(AtomicU64::new(1)),
            jobs: Arc::new(RwLock::new(HashMap::new())),
            settings,
            paths,
            events,
            rt,
        }
    }

    pub fn list_jobs(&self) -> Vec<RecordingJobInfo> {
        let mut list: Vec<RecordingJobInfo> = self
            .jobs
            .read()
            .map(|g| g.values().map(|j| j.info.clone()).collect())
            .unwrap_or_default();
        list.sort_by(|a, b| b.id.cmp(&a.id));
        list
    }

    pub fn start_job(&self, mut req: ClipRequest) -> Result<u64> {
        let ffmpeg_cfg = self.settings.get_str("advanced.ffmpegPath", "");
        let ffmpeg_bin = resolve_binary(&ffmpeg_cfg, &self.paths.app_dir, "ffmpeg")
            .ok_or_else(|| anyhow::anyhow!("FFmpeg executable not found on PATH or configured path"))?;

        if let Some(parent) = PathBuf::from(&req.output_path).parent() {
            let _ = std::fs::create_dir_all(parent);
        }
        if req.user_agent.is_none() {
            req.user_agent = Some(self.settings.get_str("streaming.userAgent", "Keplr/1.0"));
        }

        let args = build_ffmpeg_args(&req)?;
        let id = self.next_id.fetch_add(1, Ordering::Relaxed);
        let total_dur = match (req.start_sec, req.end_sec) {
            (Some(s), Some(e)) if e > s => e - s,
            _ => 0.0,
        };

        let info = RecordingJobInfo {
            id,
            mode: req.mode,
            source: req.source.clone(),
            output_path: req.output_path.clone(),
            status: "running".into(),
            progress_pct: 0.0,
            out_time_sec: 0.0,
            total_duration_sec: total_dur,
            speed: String::new(),
            bytes_written: 0,
            error: String::new(),
        };

        let cancel = Arc::new(AtomicBool::new(false));
        {
            let mut g = self.jobs.write().unwrap();
            g.insert(
                id,
                ActiveJob {
                    info: info.clone(),
                    cancel: cancel.clone(),
                },
            );
        }
        self.emit_jobs();

        let mgr = self.clone();
        self.rt.spawn(async move {
            mgr.run_ffmpeg_task(id, ffmpeg_bin, args, total_dur, cancel).await;
        });

        Ok(id)
    }

    pub fn cancel_job(&self, id: u64) -> Result<()> {
        if let Ok(g) = self.jobs.read() {
            if let Some(j) = g.get(&id) {
                j.cancel.store(true, Ordering::SeqCst);
            }
        }
        Ok(())
    }

    async fn run_ffmpeg_task(
        self,
        id: u64,
        ffmpeg_bin: PathBuf,
        args: Vec<String>,
        total_dur: f64,
        cancel: Arc<AtomicBool>,
    ) {
        let mut cmd = Command::new(&ffmpeg_bin);
        cmd.args(&args)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());

        #[cfg(windows)]
        {
            const CREATE_NO_WINDOW: u32 = 0x08000000;
            cmd.creation_flags(CREATE_NO_WINDOW);
        }

        let mut child = match cmd.spawn() {
            Ok(c) => c,
            Err(e) => {
                self.finish_job(id, "failed", format!("Failed to spawn ffmpeg: {e}"));
                return;
            }
        };

        let mut stdin = child.stdin.take();
        let stdout = child.stdout.take();
        let stderr = child.stderr.take();

        let err_buf = Arc::new(tokio::sync::Mutex::new(String::new()));
        if let Some(se) = stderr {
            let eb = err_buf.clone();
            tokio::spawn(async move {
                let mut reader = BufReader::new(se).lines();
                while let Ok(Some(line)) = reader.next_line().await {
                    let mut g = eb.lock().await;
                    if g.len() < 2048 {
                        g.push_str(&line);
                        g.push('\n');
                    }
                }
            });
        }

        if let Some(so) = stdout {
            let mut lines = BufReader::new(so).lines();
            loop {
                if cancel.load(Ordering::Relaxed) {
                    if let Some(ref mut si) = stdin {
                        let _ = si.write_all(b"q\n").await;
                        let _ = si.flush().await;
                    }
                    let _ = tokio::time::timeout(std::time::Duration::from_secs(2), child.wait()).await;
                    let _ = child.kill().await;
                    self.finish_job(id, "cancelled", String::new());
                    return;
                }

                match tokio::time::timeout(std::time::Duration::from_millis(250), lines.next_line()).await {
                    Ok(Ok(Some(line))) => {
                        if let Some((k, v)) = line.split_once('=') {
                            self.update_progress_kv(id, k.trim(), v.trim(), total_dur);
                        }
                    }
                    Ok(Ok(None)) => break,
                    Ok(Err(_)) => break,
                    Err(_) => continue,
                }
            }
        }

        let status = child.wait().await;
        if cancel.load(Ordering::Relaxed) {
            self.finish_job(id, "cancelled", String::new());
            return;
        }
        match status {
            Ok(s) if s.success() => self.finish_job(id, "completed", String::new()),
            Ok(s) => {
                let err = err_buf.lock().await.clone();
                self.finish_job(
                    id,
                    "failed",
                    if err.is_empty() {
                        format!("FFmpeg exited with code {:?}", s.code())
                    } else {
                        err
                    },
                );
            }
            Err(e) => self.finish_job(id, "failed", e.to_string()),
        }
    }

    fn update_progress_kv(&self, id: u64, key: &str, val: &str, total_dur: f64) {
        let mut emit = false;
        if let Ok(mut g) = self.jobs.write() {
            if let Some(job) = g.get_mut(&id) {
                match key {
                    "out_time_us" => {
                        if let Ok(us) = val.parse::<f64>() {
                            job.info.out_time_sec = (us / 1_000_000.0).max(0.0);
                            if total_dur > 0.0 {
                                job.info.progress_pct = ((job.info.out_time_sec / total_dur) * 100.0).clamp(0.0, 99.9);
                            }
                        }
                    }
                    "total_size" => {
                        if let Ok(b) = val.parse::<u64>() {
                            job.info.bytes_written = b;
                        }
                    }
                    "speed" => {
                        job.info.speed = val.to_string();
                    }
                    "progress" => {
                        emit = true;
                    }
                    _ => {}
                }
            }
        }
        if emit {
            self.emit_jobs();
        }
    }

    fn finish_job(&self, id: u64, status: &str, error: String) {
        if let Ok(mut g) = self.jobs.write() {
            if let Some(job) = g.get_mut(&id) {
                job.info.status = status.to_string();
                if status == "completed" {
                    job.info.progress_pct = 100.0;
                }
                job.info.error = error;
            }
        }
        self.emit_jobs();
    }

    fn emit_jobs(&self) {
        self.events.emit("recording://jobs", &self.list_jobs());
    }
}
