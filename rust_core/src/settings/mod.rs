use anyhow::{Context, Result};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Arc, RwLock};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SettingsBackup {
    pub keplr_backup_version: u32,
    pub settings: Map<String, Value>,
}

#[derive(Clone)]
pub struct SettingsStore {
    path: Arc<PathBuf>,
    data: Arc<RwLock<Map<String, Value>>>,
}

impl SettingsStore {
    pub fn load_or_create(path: &Path) -> Result<Self> {
        let mut defaults = Self::default_map();
        let mut migrated = false;
        if path.exists() {
            if let Ok(raw) = fs::read_to_string(path) {
                if let Ok(Value::Object(loaded)) = serde_json::from_str::<Value>(&raw) {
                    let loaded_scale_ver = loaded
                        .get("subtitles.scaleVersion")
                        .and_then(|v| v.as_i64())
                        .unwrap_or(0);
                    for (k, v) in loaded {
                        defaults.insert(k, v);
                    }
                    migrated = Self::migrate_legacy_loaded_defaults(&mut defaults, loaded_scale_ver);
                }
            }
        }
        Self::normalize_loaded_map(&mut defaults);
        defaults.remove("compact.borderless");
        let store = Self {
            path: Arc::new(path.to_path_buf()),
            data: Arc::new(RwLock::new(defaults)),
        };
        if !path.exists() || migrated {
            let _ = store.save();
        }
        Ok(store)
    }

    pub fn default_map() -> Map<String, Value> {
        let mut m = Map::new();
        let mut s = |k: &str, v: Value| {
            m.insert(k.to_string(), v);
        };

        // 1. General
        s("general.resumePlayback", Value::Bool(true));
        s("general.resumeMinSeconds", Value::from(10));
        s("general.confirmOnExitWhileRecording", Value::Bool(true));
        s("general.checkUpdatesOnStartup", Value::Bool(true));
        s("general.osdMessages", Value::Bool(true));

        // 2. Appearance & Liquid Glass
        s("appearance.themeId", Value::from("keplr-dark"));
        s("appearance.layoutId", Value::from("standard"));
        s("appearance.interfaceMode", Value::from("standard")); // standard | minimal
        s("appearance.windowWidth", Value::from(1280));
        s("appearance.windowHeight", Value::from(780));
        s("appearance.startFullscreen", Value::Bool(false));
        s("appearance.autoHideControls", Value::Bool(true));
        s("appearance.autoHideDelayMs", Value::from(2500));
        s("appearance.autoHidePlaylistInMinimal", Value::Bool(true));
        s("appearance.windowOpacity", Value::from(1.0));
        s("appearance.glassOpacity", Value::from(0.73));
        s("appearance.blurIntensity", Value::from(28));
        s("appearance.cornerRadius", Value::from(10));
        s("appearance.controlSize", Value::from("normal")); // normal | large
        s("appearance.fontSize", Value::from(13));
        s("appearance.animationsEnabled", Value::Bool(true));
        s("appearance.uiScale", Value::from(1.0));

        // 3. Playback
        s("playback.autoplay", Value::Bool(true));
        s("playback.defaultSpeed", Value::from(1.0));
        s("playback.seekStepSeconds", Value::from(5));
        s("playback.seekStepSmallSec", Value::from(5));
        s("playback.seekStepLargeSec", Value::from(30));
        s("playback.hwdec", Value::from("auto-safe"));
        s("playback.videoSync", Value::from("audio"));
        s("playback.autoPlayNext", Value::Bool(true));
        s("playback.loopPlaylist", Value::Bool(false));
        s("playback.showRemainingTime", Value::Bool(false));

        // 4. Video
        s("video.voBackend", Value::from("gpu-next"));
        s("video.gpuApi", Value::from("d3d11"));
        s("video.deinterlace", Value::from("auto"));
        s("video.hdrToneMapping", Value::Bool(true));
        s("video.hdrPassthrough", Value::Bool(false));
        s("video.toneMappingAlgo", Value::from("spline"));
        s("video.scaleFilter", Value::from("ewa_lanczossharp"));
        s("video.aspectOverride", Value::from("auto"));
        s("video.screenshotDir", Value::from(""));
        s("video.screenshotFormat", Value::from("png"));
        s("video.screenshotIncludeSubs", Value::Bool(true));

        // 5. Audio
        s("audio.volume", Value::from(85));
        s("audio.maxVolume", Value::from(150));
        s("audio.normalize", Value::Bool(false));
        s("audio.device", Value::from("auto"));
        s("audio.equalizerEnabled", Value::Bool(false));
        s("audio.equalizerPreset", Value::from("Flat"));
        s("audio.visualizerEnabled", Value::Bool(false));
        s("audio.visualizerMode", Value::from("bars"));

        // 6. Subtitles
        s("subtitles.autoLoad", Value::Bool(true));
        s("subtitles.preferredLangs", Value::from("eng,en"));
        s("subtitles.fontFamily", Value::from("Segoe UI"));
        s("subtitles.fontSize", Value::from(42));
        s("subtitles.scalePercent", Value::from(100));
        s("subtitles.scale", Value::from(1.0));
        s("subtitles.assOverride", Value::from("strip"));
        s("subtitles.color", Value::from("#FFFFFFFF"));
        s("subtitles.borderSize", Value::from(2.0));
        s("subtitles.v2Migrated", Value::Bool(true));
        s("subtitles.scaleVersion", Value::from(6));

        // 7. Playlist
        s("playlist.rememberLast", Value::Bool(true));
        s("playlist.shuffle", Value::Bool(false));
        s("playlist.repeatMode", Value::from("off")); // off | all | one
        s("playlist.backgroundProbe", Value::Bool(false));

        // 8. IPTV
        s("iptv.epgXmltvUrl", Value::from(""));
        s("iptv.epgRefreshHours", Value::from(12));
        s("iptv.showEpgNowNext", Value::Bool(true));
        s("iptv.enableChannelLogos", Value::Bool(true));

        // 9. Streaming
        s("streaming.userAgent", Value::from("Keplr/1.0 (libmpv)"));
        s("streaming.timeoutSec", Value::from(15));
        s("streaming.cacheSecs", Value::from(30));
        s("streaming.demuxerMaxBytesMb", Value::from(150));
        s("streaming.autoReconnect", Value::Bool(true));

        // 10. Recording
        s("recording.outputDir", Value::from(""));
        s("recording.defaultFormat", Value::from("mp4"));
        s("recording.preferStreamCopy", Value::Bool(true));
        s("recording.reencodeCodec", Value::from("libx264"));
        s("recording.reencodeCrf", Value::from(18));

        // 11. Media Library
        s("library.enabled", Value::Bool(true));
        s("library.scanOnStartup", Value::Bool(false));
        s("library.extractThumbnails", Value::Bool(true));

        // 12. Picture-in-Picture
        s("pip.alwaysOnTop", Value::Bool(true));
        s("pip.borderless", Value::Bool(true));
        s("pip.width", Value::from(440));
        s("pip.height", Value::from(250));
        s("pip.opacity", Value::from(1.0));

        // 13. Keyboard Shortcuts
        s("shortcuts.mediaKeysEnabled", Value::Bool(true));

        // 14. Plugins
        s("plugins.enableSandboxPlugins", Value::Bool(true));
        s("plugins.allowNativePlugins", Value::Bool(false));
        s("plugins.autoCheckUpdates", Value::Bool(false));

        // 15. Updates
        s("updates.channel", Value::from("stable"));
        s("updates.manifestUrl", Value::from("https://raw.githubusercontent.com/keplr-player/releases/main/manifest.json"));
        s("updates.autoDownload", Value::Bool(false));

        // 16. Advanced
        s("advanced.mpvExtraOptions", Value::from(""));
        s("advanced.thumbnailPreviewEnabled", Value::Bool(true));
        s("advanced.thumbnailCacheMaxMb", Value::from(512));
        s("advanced.ffmpegPath", Value::from(""));
        s("advanced.ffprobePath", Value::from(""));

        m
    }

    pub fn save(&self) -> Result<()> {
        let snapshot = {
            let guard = self.data.read().map_err(|_| anyhow::anyhow!("Settings lock poisoned"))?;
            guard.clone()
        };
        let parent = self.path.parent().unwrap_or_else(|| Path::new("."));
        fs::create_dir_all(parent)?;
        let tmp = self.path.with_extension("json.tmp");
        let text = serde_json::to_string_pretty(&Value::Object(snapshot))?;
        fs::write(&tmp, text)?;
        fs::rename(&tmp, self.path.as_ref())
            .with_context(|| format!("Failed to commit settings to {}", self.path.display()))?;
        Ok(())
    }

    pub fn all(&self) -> Map<String, Value> {
        self.data.read().map(|g| g.clone()).unwrap_or_default()
    }

    pub fn get(&self, key: &str) -> Option<Value> {
        self.data.read().ok()?.get(key).cloned()
    }

    pub fn get_str(&self, key: &str, fallback: &str) -> String {
        self.get(key)
            .and_then(|v| v.as_str().map(str::to_string))
            .unwrap_or_else(|| fallback.to_string())
    }

    pub fn get_bool(&self, key: &str, fallback: bool) -> bool {
        self.get(key).and_then(|v| v.as_bool()).unwrap_or(fallback)
    }

    pub fn get_i64(&self, key: &str, fallback: i64) -> i64 {
        self.get(key).and_then(|v| v.as_i64()).unwrap_or(fallback)
    }

    pub fn get_f64(&self, key: &str, fallback: f64) -> f64 {
        self.get(key).and_then(|v| v.as_f64()).unwrap_or(fallback)
    }

    pub fn set(&self, key: String, val: Value) -> Result<()> {
        {
            let mut guard = self.data.write().map_err(|_| anyhow::anyhow!("Settings lock poisoned"))?;
        if key == "appearance.interfaceMode" || key == "appearance.layoutId" {
            let norm = match val.as_str().unwrap_or("standard") {
                "minimal" => "minimal",
                _ => "standard",
            };
            let v = Value::from(norm);
            guard.insert("appearance.interfaceMode".to_string(), v.clone());
            guard.insert("appearance.layoutId".to_string(), v);
        } else if key == "playback.seekStepSeconds" || key == "playback.seekStepSmallSec" {
            let step = val
                .as_i64()
                .or_else(|| val.as_f64().map(|f| f.round() as i64))
                .unwrap_or(5)
                .clamp(1, 60);
            let v = Value::from(step);
            guard.insert("playback.seekStepSeconds".to_string(), v.clone());
            guard.insert("playback.seekStepSmallSec".to_string(), v);
        } else if key == "subtitles.scalePercent" {
            let pct = val
                .as_i64()
                .or_else(|| val.as_f64().map(|f| f.round() as i64))
                .unwrap_or(100)
                .clamp(50, 200);
            let sub_scale = ((pct as f64) / 100.0).clamp(0.5, 2.0);
            guard.insert("subtitles.scalePercent".to_string(), Value::from(pct));
            guard.insert("subtitles.scale".to_string(), Value::from(sub_scale));
            guard.insert("subtitles.scaleVersion".to_string(), Value::from(6));
        } else if key == "subtitles.scale" {
            let raw = val.as_f64().unwrap_or(1.0);
            let norm = (if raw > 3.0 { raw / 100.0 } else { raw }).clamp(0.5, 2.0);
            let pct = (norm * 100.0).round().clamp(50.0, 200.0) as i64;
            guard.insert("subtitles.scale".to_string(), Value::from(norm));
            guard.insert("subtitles.scalePercent".to_string(), Value::from(pct));
            guard.insert("subtitles.scaleVersion".to_string(), Value::from(6));
        } else if key == "subtitles.fontSize" {
            let fs = val.as_i64().or_else(|| val.as_f64().map(|f| f.round() as i64)).unwrap_or(42).clamp(24, 64);
            guard.insert(key, Value::from(fs));
            guard.insert("subtitles.scaleVersion".to_string(), Value::from(6));
        } else {
            guard.insert(key, val);
        }
    }
    self.save()
}

fn migrate_legacy_loaded_defaults(m: &mut Map<String, Value>, loaded_scale_ver: i64) -> bool {
    let mut changed = false;

    let fs = m
        .get("subtitles.fontSize")
        .and_then(|v| v.as_f64().or_else(|| v.as_i64().map(|i| i as f64)))
        .unwrap_or(42.0);
    let raw_scale = m
        .get("subtitles.scale")
        .and_then(|v| v.as_f64().or_else(|| v.as_i64().map(|i| i as f64)))
        .unwrap_or(1.0);
    let norm_scale = if raw_scale > 3.0 { raw_scale / 100.0 } else { raw_scale };

    if loaded_scale_ver < 6 {
        if fs < 32.0 {
            m.insert("subtitles.fontSize".to_string(), Value::from(42));
        }
        if norm_scale < 0.85 {
            m.insert("subtitles.scale".to_string(), Value::from(1.0));
            m.insert("subtitles.scalePercent".to_string(), Value::from(100));
        }
        let ov = m.get("subtitles.assOverride").and_then(|v| v.as_str()).unwrap_or("");
        if ov.is_empty() || ov == "no" || ov == "scale" || ov == "force" {
            m.insert("subtitles.assOverride".to_string(), Value::from("strip"));
        }
        if m.get("video.toneMappingAlgo").and_then(|v| v.as_str()) == Some("bt.2446a") {
            m.insert("video.toneMappingAlgo".to_string(), Value::from("spline"));
        }
        if !m.contains_key("video.hdrPassthrough") {
            m.insert("video.hdrPassthrough".to_string(), Value::Bool(false));
        }
        m.insert("subtitles.v2Migrated".to_string(), Value::Bool(true));
        m.insert("subtitles.scaleVersion".to_string(), Value::from(6));
        changed = true;
    }
    changed
}

fn normalize_loaded_map(m: &mut Map<String, Value>) {
    let mode = m
        .get("appearance.interfaceMode")
        .and_then(|v| v.as_str())
        .unwrap_or("standard");
    let norm_mode = if mode == "minimal" { "minimal" } else { "standard" };
    m.insert("appearance.interfaceMode".to_string(), Value::from(norm_mode));

    let lid = m
        .get("appearance.layoutId")
        .and_then(|v| v.as_str())
        .unwrap_or("standard");
    if lid == "compact" {
        m.insert("appearance.layoutId".to_string(), Value::from("standard"));
    }

    // Clamp subtitle scales (100% -> 1.0, [0.5, 2.0]) and base font sizes ([24, 64])
    let pct = m
        .get("subtitles.scalePercent")
        .and_then(|v| v.as_i64().or_else(|| v.as_f64().map(|f| f.round() as i64)))
        .map(|p| p.clamp(50, 200))
        .unwrap_or_else(|| {
            let raw_s = m.get("subtitles.scale").and_then(|v| v.as_f64()).unwrap_or(1.0);
            if raw_s > 3.0 {
                (raw_s.round() as i64).clamp(50, 200)
            } else {
                (raw_s * 100.0).round().clamp(50.0, 200.0) as i64
            }
        });
    let norm_scale = ((pct as f64) / 100.0).clamp(0.5, 2.0);
    m.insert("subtitles.scalePercent".to_string(), Value::from(pct));
    m.insert("subtitles.scale".to_string(), Value::from(norm_scale));

    let fs = m
        .get("subtitles.fontSize")
        .and_then(|v| v.as_i64().or_else(|| v.as_f64().map(|f| f.round() as i64)))
        .unwrap_or(42)
        .clamp(24, 64);
    m.insert("subtitles.fontSize".to_string(), Value::from(fs));
}

    pub fn patch(&self, updates: Map<String, Value>) -> Result<()> {
        {
            let mut guard = self.data.write().map_err(|_| anyhow::anyhow!("Settings lock poisoned"))?;
            for (k, v) in updates {
                guard.insert(k, v);
            }
            Self::normalize_loaded_map(&mut guard);
        }
        self.save()
    }

    pub fn reset_all(&self) -> Result<()> {
        {
            let mut guard = self.data.write().map_err(|_| anyhow::anyhow!("Settings lock poisoned"))?;
            *guard = Self::default_map();
        }
        self.save()
    }

    pub fn reset_category(&self, category: &str) -> Result<()> {
        let prefix = format!("{category}.");
        let defs = Self::default_map();
        {
            let mut guard = self.data.write().map_err(|_| anyhow::anyhow!("Settings lock poisoned"))?;
            for (k, v) in defs {
                if k.starts_with(&prefix) {
                    guard.insert(k, v);
                }
            }
        }
        self.save()
    }

    pub fn export_backup(&self, dest: &Path) -> Result<()> {
        let backup = SettingsBackup {
            keplr_backup_version: 1,
            settings: self.all(),
        };
        fs::write(dest, serde_json::to_string_pretty(&backup)?)?;
        Ok(())
    }

    pub fn import_backup(&self, src: &Path) -> Result<()> {
        let raw = fs::read_to_string(src)?;
        let val: Value = serde_json::from_str(&raw)?;
        let obj = val
            .get("settings")
            .and_then(|s| s.as_object())
            .or_else(|| val.as_object())
            .ok_or_else(|| anyhow::anyhow!("Invalid settings backup JSON"))?
            .clone();

        let mut merged = Self::default_map();
        for (k, v) in obj {
            merged.insert(k, v);
        }
        {
            let mut guard = self.data.write().map_err(|_| anyhow::anyhow!("Settings lock poisoned"))?;
            *guard = merged;
        }
        self.save()
    }
}
