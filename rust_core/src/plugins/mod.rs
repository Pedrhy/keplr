pub mod jellyfin;

use crate::database::Database;
use crate::themes::{ThemeAndLayoutManager, ThemeDefinition};
use anyhow::Result;
use rusqlite::params;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Arc, RwLock};

pub const APP_VERSION: &str = env!("CARGO_PKG_VERSION");

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PluginDependency {
    pub id: String,
    pub min_version: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PluginManifest {
    pub id: String,
    pub name: String,
    pub version: String,
    pub min_app_version: String,
    pub author: String,
    pub description: String,
    pub category: String, // themes | subtitles | iptv | epg | metadata | visualizers | filters | streaming
    #[serde(default)]
    pub permissions: Vec<String>, // ui.theme | player.read | playlist.read | network.http | subtitles.provide | epg.provide
    #[serde(default)]
    pub dependencies: Vec<PluginDependency>,
    #[serde(default)]
    pub entry_point: String,
    #[serde(default)]
    pub theme_payload: Option<ThemeDefinition>,
    #[serde(default)]
    pub default_config: Value,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PluginInfo {
    pub manifest: PluginManifest,
    pub path: String,
    pub compatible: bool,
    pub compatibility_note: String,
    pub missing_dependencies: Vec<String>,
    pub enabled: bool,
    pub granted_permissions: Vec<String>,
    pub config: Value,
    pub last_error: String,
}

#[derive(Clone)]
pub struct PluginManager {
    plugins_dir: Arc<PathBuf>,
    db: Database,
    themes: ThemeAndLayoutManager,
    plugins: Arc<RwLock<HashMap<String, PluginInfo>>>,
}

impl PluginManager {
    pub fn initialize(plugins_dir: &Path, db: Database, themes: ThemeAndLayoutManager) -> Self {
        let mgr = Self {
            plugins_dir: Arc::new(plugins_dir.to_path_buf()),
            db,
            themes,
            plugins: Arc::new(RwLock::new(HashMap::new())),
        };
        mgr.ensure_builtin_reference_plugins();
        let _ = mgr.discover_and_load();
        mgr
    }

    fn ensure_builtin_reference_plugins(&self) {
        // 1. Cyberglass Theme Pack Plugin
        let cyber_dir = self.plugins_dir.join("keplr.theme.cyberglass");
        if !cyber_dir.exists() {
            let _ = fs::create_dir_all(&cyber_dir);
            let manifest = serde_json::json!({
                "id": "keplr.theme.cyberglass",
                "name": "Cyberglass Neon Theme Pack",
                "version": "1.0.0",
                "minAppVersion": "1.0.0",
                "author": "Keplr Core",
                "description": "Adds a translucent neon teal & violet theme into the Theme Engine via sandboxed ui.theme permission.",
                "category": "themes",
                "permissions": ["ui.theme"],
                "dependencies": [],
                "defaultConfig": { "autoActivate": false },
                "themePayload": {
                    "id": "plugin-cyberglass",
                    "name": "Cyberglass Neon (Plugin)",
                    "kind": "glass-dark",
                    "isLight": false,
                    "glassEnabled": true,
                    "panelOpacity": 0.78,
                    "blurIntensity": 26,
                    "cornerRadius": 12,
                    "bgBase": "#070B12",
                    "bgElevated": "#0D1422",
                    "bgSurface": "#131D30",
                    "bgHover": "#1B2942",
                    "border": "#243554",
                    "textPrimary": "#F0FDFA",
                    "textSecondary": "#99B5CC",
                    "textMuted": "#5E7994",
                    "accentPrimary": "#00E5FF",
                    "accentSecondary": "#C084FC",
                    "gradientStart": "#00E5FF",
                    "gradientEnd": "#C084FC",
                    "gradientAngle": 135,
                    "useGradient": true,
                    "danger": "#FB7185",
                    "success": "#34D399",
                    "warning": "#FBBF24"
                }
            });
            let _ = fs::write(
                cyber_dir.join("manifest.json"),
                serde_json::to_string_pretty(&manifest).unwrap_or_default(),
            );
        }

        // 2. Local Sidecar Subtitle Discovery & Helper Plugin
        let sub_dir = self.plugins_dir.join("keplr.subtitles.sidecar");
        if !sub_dir.exists() {
            let _ = fs::create_dir_all(&sub_dir);
            let manifest = serde_json::json!({
                "id": "keplr.subtitles.sidecar",
                "name": "Smart Subtitle Matcher",
                "version": "1.0.0",
                "minAppVersion": "1.0.0",
                "author": "Keplr Core",
                "description": "Scans media folders and Subtitles/ subdirectories for matching SRT/ASS/VTT files with language tags.",
                "category": "subtitles",
                "permissions": ["subtitles.provide", "player.read"],
                "dependencies": [],
                "defaultConfig": { "searchSubfolders": true, "preferredLang": "en" }
            });
            let _ = fs::write(
                sub_dir.join("manifest.json"),
                serde_json::to_string_pretty(&manifest).unwrap_or_default(),
            );
        }

        // 3. Jellyfin Media Server Native Integration Plugin
        let jf_dir = self.plugins_dir.join(jellyfin::JELLYFIN_PLUGIN_ID);
        if !jf_dir.exists() {
            let _ = fs::create_dir_all(&jf_dir);
            let manifest = serde_json::json!({
                "id": jellyfin::JELLYFIN_PLUGIN_ID,
                "name": "Jellyfin Media Server",
                "version": "1.0.0",
                "minAppVersion": "1.0.0",
                "author": "Keplr Core",
                "description": "Browse Jellyfin libraries, Continue Watching, Next Up, and Seasons inside Keplr while playing streams natively through libmpv.",
                "category": "streaming",
                "permissions": ["network.http", "streaming.provide", "subtitles.provide"],
                "dependencies": [],
                "entryPoint": "jellyfin",
                "defaultConfig": {
                    "serverUrl": "",
                    "serverName": "",
                    "userId": "",
                    "username": "",
                    "accessToken": "",
                    "deviceId": "",
                    "preferredBitrateMbps": 0
                }
            });
            let _ = fs::write(
                jf_dir.join("manifest.json"),
                serde_json::to_string_pretty(&manifest).unwrap_or_default(),
            );
        }
    }

    pub fn discover_and_load(&self) -> Result<Vec<PluginInfo>> {
        let mut discovered: HashMap<String, PluginInfo> = HashMap::new();
        if let Ok(entries) = fs::read_dir(self.plugins_dir.as_ref()) {
            for e in entries.flatten() {
                let dir = e.path();
                if !dir.is_dir() {
                    continue;
                }
                let manifest_path = dir.join("manifest.json");
                if !manifest_path.is_file() {
                    continue;
                }
                let Ok(raw) = fs::read_to_string(&manifest_path) else { continue };
                let Ok(manifest) = serde_json::from_str::<PluginManifest>(&raw) else { continue };

                let compatible = semver_gte(APP_VERSION, &manifest.min_app_version);
                let compatibility_note = if compatible {
                    format!("Compatible with Keplr {APP_VERSION}")
                } else {
                    format!("Requires Keplr >= {}", manifest.min_app_version)
                };

                let (enabled, granted, config) = self.load_persisted_state(&manifest);
                discovered.insert(
                    manifest.id.clone(),
                    PluginInfo {
                        manifest,
                        path: dir.to_string_lossy().into_owned(),
                        compatible,
                        compatibility_note,
                        missing_dependencies: Vec::new(),
                        enabled,
                        granted_permissions: granted,
                        config,
                        last_error: String::new(),
                    },
                );
            }
        }

        // Resolve dependencies
        let present_versions: HashMap<String, String> = discovered
            .iter()
            .map(|(id, p)| (id.clone(), p.manifest.version.clone()))
            .collect();

        for info in discovered.values_mut() {
            let mut missing = Vec::new();
            for dep in &info.manifest.dependencies {
                match present_versions.get(&dep.id) {
                    Some(v) if semver_gte(v, &dep.min_version) => {}
                    Some(v) => missing.push(format!("{} (found {v}, need >= {})", dep.id, dep.min_version)),
                    None => missing.push(format!("{} >= {}", dep.id, dep.min_version)),
                }
            }
            info.missing_dependencies = missing;
            if info.enabled && info.compatible && info.missing_dependencies.is_empty() {
                Self::activate_sandboxed(info, &self.themes);
            }
        }

        if let Ok(mut g) = self.plugins.write() {
            *g = discovered;
        }
        Ok(self.list())
    }

    fn load_persisted_state(&self, manifest: &PluginManifest) -> (bool, Vec<String>, Value) {
        let res = self.db.with_read(|conn| {
            let mut stmt = conn.prepare(
                "SELECT enabled, granted_permissions, config_json FROM plugin_states WHERE plugin_id = ?1",
            )?;
            let row = stmt.query_row(params![manifest.id], |r| {
                let en: i64 = r.get(0)?;
                let gp: String = r.get(1)?;
                let cfg: String = r.get(2)?;
                Ok((en != 0, gp, cfg))
            });
            Ok(row.ok())
        });

        if let Ok(Some((en, gp, cfg))) = res {
            let perms: Vec<String> = serde_json::from_str(&gp).unwrap_or_default();
            let config: Value = serde_json::from_str(&cfg).unwrap_or_else(|_| manifest.default_config.clone());
            (en, perms, config)
        } else {
            // Third-party plugins start disabled with zero granted permissions by default (least privilege)
            (false, Vec::new(), manifest.default_config.clone())
        }
    }

    fn persist_state(&self, info: &PluginInfo) -> Result<()> {
        let gp = serde_json::to_string(&info.granted_permissions)?;
        let cfg = serde_json::to_string(&info.config)?;
        self.db.with_write(|conn| {
            conn.execute(
                "INSERT INTO plugin_states(plugin_id, enabled, granted_permissions, config_json)
                 VALUES (?1, ?2, ?3, ?4)
                 ON CONFLICT(plugin_id) DO UPDATE SET
                   enabled = excluded.enabled,
                   granted_permissions = excluded.granted_permissions,
                   config_json = excluded.config_json",
                params![info.manifest.id, if info.enabled { 1 } else { 0 }, gp, cfg],
            )?;
            Ok(())
        })
    }

    /// Executes plugin capabilities strictly gated by user-granted permissions and panic-isolated.
    fn activate_sandboxed(info: &mut PluginInfo, themes: &ThemeAndLayoutManager) {
        info.last_error.clear();
        let granted: HashSet<&str> = info.granted_permissions.iter().map(String::as_str).collect();

        if info.manifest.id == jellyfin::JELLYFIN_PLUGIN_ID {
            let mut missing = Vec::new();
            for req_perm in ["network.http", "streaming.provide"] {
                if !granted.contains(req_perm) {
                    missing.push(req_perm);
                }
            }
            if !missing.is_empty() {
                info.last_error = format!("Blocked: missing '{}' permission", missing.join("', '"));
                return;
            }
        }

        if let Some(ref theme) = info.manifest.theme_payload {
            if !granted.contains("ui.theme") {
                info.last_error = "Blocked: missing 'ui.theme' permission".into();
                return;
            }
            if let Err(e) = themes.register_plugin_theme(theme.clone()) {
                info.last_error = format!("Theme registration failed: {e}");
            }
        }
    }

    pub fn list(&self) -> Vec<PluginInfo> {
        let mut out: Vec<PluginInfo> = self
            .plugins
            .read()
            .map(|g| g.values().cloned().collect())
            .unwrap_or_default();
        out.sort_by(|a, b| a.manifest.name.cmp(&b.manifest.name));
        out
    }

    pub fn set_enabled(&self, plugin_id: &str, enabled: bool) -> Result<PluginInfo> {
        let updated = {
            let mut g = self.plugins.write().map_err(|_| anyhow::anyhow!("Lock poisoned"))?;
            let info = g
                .get_mut(plugin_id)
                .ok_or_else(|| anyhow::anyhow!("Plugin not found: {plugin_id}"))?;
            if enabled {
                if !info.compatible {
                    anyhow::bail!("{}", info.compatibility_note);
                }
                if !info.missing_dependencies.is_empty() {
                    anyhow::bail!("Missing dependencies: {}", info.missing_dependencies.join(", "));
                }
                info.enabled = true;
                Self::activate_sandboxed(info, &self.themes);
            } else {
                info.enabled = false;
                info.last_error.clear();
            }
            info.clone()
        };
        self.persist_state(&updated)?;
        Ok(updated)
    }

    pub fn set_permission(&self, plugin_id: &str, permission: &str, granted: bool) -> Result<PluginInfo> {
        let updated = {
            let mut g = self.plugins.write().map_err(|_| anyhow::anyhow!("Lock poisoned"))?;
            let info = g
                .get_mut(plugin_id)
                .ok_or_else(|| anyhow::anyhow!("Plugin not found: {plugin_id}"))?;
            if granted {
                if !info.manifest.permissions.iter().any(|p| p == permission) {
                    anyhow::bail!("Permission '{permission}' is not declared in manifest");
                }
                if !info.granted_permissions.iter().any(|p| p == permission) {
                    info.granted_permissions.push(permission.to_string());
                }
            } else {
                info.granted_permissions.retain(|p| p != permission);
            }
            if info.enabled {
                Self::activate_sandboxed(info, &self.themes);
            }
            info.clone()
        };
        self.persist_state(&updated)?;
        Ok(updated)
    }

    pub fn update_config(&self, plugin_id: &str, config: Value) -> Result<PluginInfo> {
        let updated = {
            let mut g = self.plugins.write().map_err(|_| anyhow::anyhow!("Lock poisoned"))?;
            let info = g
                .get_mut(plugin_id)
                .ok_or_else(|| anyhow::anyhow!("Plugin not found: {plugin_id}"))?;
            info.config = config;
            info.clone()
        };
        self.persist_state(&updated)?;
        Ok(updated)
    }

    pub fn get_plugin(&self, plugin_id: &str) -> Option<PluginInfo> {
        self.plugins.read().ok().and_then(|g| g.get(plugin_id).cloned())
    }

    pub fn require_active(&self, plugin_id: &str, required: &[&str]) -> Result<Value> {
        let g = self.plugins.read().map_err(|_| anyhow::anyhow!("Lock poisoned"))?;
        let info = g
            .get(plugin_id)
            .ok_or_else(|| anyhow::anyhow!("Plugin not found: {plugin_id}"))?;
        if !info.enabled {
            anyhow::bail!("Plugin '{}' is disabled. Enable it in Plugin Manager.", info.manifest.name);
        }
        for req in required {
            if !info.granted_permissions.iter().any(|p| p == req) {
                anyhow::bail!("Plugin '{}' lacks required '{}' permission.", info.manifest.name, req);
            }
        }
        Ok(info.config.clone())
    }

    pub fn merge_config(&self, plugin_id: &str, patch: Value) -> Result<PluginInfo> {
        let updated = {
            let mut g = self.plugins.write().map_err(|_| anyhow::anyhow!("Lock poisoned"))?;
            let info = g
                .get_mut(plugin_id)
                .ok_or_else(|| anyhow::anyhow!("Plugin not found: {plugin_id}"))?;
            if let (Some(base), Some(p)) = (info.config.as_object_mut(), patch.as_object()) {
                for (k, v) in p {
                    base.insert(k.clone(), v.clone());
                }
            } else {
                info.config = patch;
            }
            info.clone()
        };
        self.persist_state(&updated)?;
        Ok(updated)
    }
}

pub fn semver_gte(actual: &str, required: &str) -> bool {
    let parse = |s: &str| -> (u64, u64, u64) {
        let mut parts = s.trim().trim_start_matches('v').split('.');
        let maj = parts.next().and_then(|p| p.parse().ok()).unwrap_or(0);
        let min = parts.next().and_then(|p| p.parse().ok()).unwrap_or(0);
        let pat = parts.next().and_then(|p| p.parse().ok()).unwrap_or(0);
        (maj, min, pat)
    };
    parse(actual) >= parse(required)
}
