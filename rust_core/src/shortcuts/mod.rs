use anyhow::Result;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Arc, RwLock};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ShortcutAction {
    pub id: String,
    pub category: String,
    pub label: String,
    pub default_key: String,
    pub current_key: String,
}

#[derive(Clone)]
pub struct ShortcutManager {
    path: Arc<PathBuf>,
    actions: Arc<RwLock<Vec<ShortcutAction>>>,
}

impl ShortcutManager {
    pub fn load_or_create(path: &Path) -> Self {
        let mut actions = Self::default_actions();
        if let Ok(raw) = fs::read_to_string(path) {
            if let Ok(overrides) = serde_json::from_str::<HashMap<String, String>>(&raw) {
                for act in &mut actions {
                    if let Some(k) = overrides.get(&act.id) {
                        act.current_key = Self::normalize_key_seq(k);
                    }
                }
            }
        }
        Self {
            path: Arc::new(path.to_path_buf()),
            actions: Arc::new(RwLock::new(actions)),
        }
    }

    fn normalize_key_seq(raw: &str) -> String {
        raw.trim()
            .replace("ArrowLeft", "Left")
            .replace("ArrowRight", "Right")
            .replace("ArrowUp", "Up")
            .replace("ArrowDown", "Down")
    }

    pub fn default_actions() -> Vec<ShortcutAction> {
        let mk = |id: &str, cat: &str, label: &str, key: &str| ShortcutAction {
            id: id.into(),
            category: cat.into(),
            label: label.into(),
            default_key: key.into(),
            current_key: key.into(),
        };
        vec![
            mk("playback.playPause", "Playback", "Play / Pause", "Space"),
            mk("playback.stop", "Playback", "Stop", "S"),
            mk("playback.frameStepFwd", "Playback", "Frame Step Forward", "."),
            mk("playback.frameStepBack", "Playback", "Frame Step Backward", ","),
            mk("playback.speedUp", "Playback", "Increase Speed (+0.1x)", "]"),
            mk("playback.speedDown", "Playback", "Decrease Speed (-0.1x)", "["),
            mk("playback.speedReset", "Playback", "Reset Speed (1.0x)", "Backspace"),
            mk("playback.abRepeat", "Playback", "Set / Clear A-B Repeat", "L"),
            mk("seek.backSmall", "Seeking", "Rewind (Seek Step)", "Left"),
            mk("seek.fwdSmall", "Seeking", "Forward (Seek Step)", "Right"),
            mk("seek.backLarge", "Seeking", "Seek Back 30s", "Ctrl+Left"),
            mk("seek.fwdLarge", "Seeking", "Seek Forward 30s", "Ctrl+Right"),
            mk("audio.volumeUp", "Audio", "Volume Up", "Up"),
            mk("audio.volumeDown", "Audio", "Volume Down", "Down"),
            mk("audio.mute", "Audio", "Mute / Unmute", "M"),
            mk("audio.cycleTrack", "Audio", "Cycle Audio Track", "A"),
            mk("subtitles.cycleTrack", "Subtitles", "Cycle Subtitle Track", "V"),
            mk("subtitles.toggle", "Subtitles", "Toggle Subtitles", "Shift+V"),
            mk("window.fullscreen", "Window", "Toggle Fullscreen", "F"),
            mk("window.pip", "Window", "Toggle Picture-in-Picture", "Ctrl+Shift+P"),
            mk("video.screenshot", "Video", "Take Screenshot", "Ctrl+S"),
            mk("video.statsOverlay", "Video", "Toggle Statistics Overlay", "I"),
            mk("playlist.next", "Playlist", "Next Item", "N"),
            mk("playlist.prev", "Playlist", "Previous Item", "P"),
            mk("playlist.togglePanel", "Playlist", "Toggle Playlist Panel", "Ctrl+L"),
            mk("clip.markStart", "Clipping", "Mark Clip Start (In)", "Ctrl+["),
            mk("clip.markEnd", "Clipping", "Mark Clip End (Out)", "Ctrl+]"),
            mk("file.open", "File", "Open Media File", "Ctrl+O"),
            mk("file.openUrl", "File", "Open Stream URL", "Ctrl+U"),
        ]
    }

    pub fn list(&self) -> Vec<ShortcutAction> {
        self.actions.read().map(|g| g.clone()).unwrap_or_default()
    }

    pub fn find_conflict(&self, action_id: &str, key_seq: &str) -> Option<String> {
        let norm = Self::normalize_key_seq(key_seq).to_lowercase();
        if norm.is_empty() {
            return None;
        }
        let guard = self.actions.read().ok()?;
        for act in guard.iter() {
            if act.id != action_id && act.current_key.trim().to_lowercase() == norm {
                return Some(act.label.clone());
            }
        }
        None
    }

    pub fn set_shortcut(&self, action_id: &str, key_seq: &str, force: bool) -> Result<Vec<ShortcutAction>> {
        let norm_owned = Self::normalize_key_seq(key_seq);
        let norm = norm_owned.as_str();
        {
            let mut guard = self.actions.write().map_err(|_| anyhow::anyhow!("Lock poisoned"))?;
            if !norm.is_empty() {
                for act in guard.iter_mut() {
                    if act.id != action_id && act.current_key.eq_ignore_ascii_case(norm) {
                        if !force {
                            anyhow::bail!("Shortcut '{norm}' conflicts with '{}'", act.label);
                        }
                        act.current_key.clear();
                    }
                }
            }
            for act in guard.iter_mut() {
                if act.id == action_id {
                    act.current_key = norm.to_string();
                    break;
                }
            }
        }
        self.save()?;
        Ok(self.list())
    }

    pub fn reset_defaults(&self) -> Result<Vec<ShortcutAction>> {
        {
            let mut guard = self.actions.write().map_err(|_| anyhow::anyhow!("Lock poisoned"))?;
            *guard = Self::default_actions();
        }
        self.save()?;
        Ok(self.list())
    }

    fn save(&self) -> Result<()> {
        let map: HashMap<String, String> = self
            .list()
            .into_iter()
            .map(|a| (a.id, a.current_key))
            .collect();
        fs::write(self.path.as_ref(), serde_json::to_string_pretty(&map)?)?;
        Ok(())
    }
}
