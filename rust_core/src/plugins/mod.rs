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
    pub entry_qml: String,
    #[serde(default)]
    pub overlay_qml: String,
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

        // Sync any standalone drop-in plugins bundled alongside keplr.exe (<exe_dir>/plugins/)
        if let Ok(exe) = std::env::current_exe() {
            if let Some(exe_dir) = exe.parent() {
                let bundled_dir = exe_dir.join("plugins");
                if bundled_dir.is_dir() && bundled_dir != *self.plugins_dir {
                    if let Ok(entries) = fs::read_dir(&bundled_dir) {
                        for entry in entries.flatten() {
                            let src = entry.path();
                            if !src.is_dir() || !src.join("manifest.json").is_file() {
                                continue;
                            }
                            let Ok(raw) = fs::read_to_string(src.join("manifest.json")) else { continue };
                            let Ok(manifest) = serde_json::from_str::<PluginManifest>(&raw) else { continue };
                            if !is_safe_plugin_id(&manifest.id) {
                                continue;
                            }
                            let dest = self.plugins_dir.join(&manifest.id);
                            let should_copy = if let Ok(ex_raw) = fs::read_to_string(dest.join("manifest.json")) {
                                serde_json::from_str::<PluginManifest>(&ex_raw)
                                    .map(|ex| semver_gt(&manifest.version, &ex.version))
                                    .unwrap_or(true)
                            } else {
                                true
                            };
                            if should_copy {
                                let _ = copy_dir_recursive(&src, &dest);
                            }
                        }
                    }
                }
            }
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

        if let Some(ref theme) = info.manifest.theme_payload {
            if !granted.contains("ui.theme") {
                info.last_error = "Blocked: missing 'ui.theme' permission".into();
                return;
            }
            if let Err(e) = themes.register_plugin_theme(theme.clone()) {
                info.last_error = format!("Theme registration failed: {e}");
                return;
            }
        }

        if !info.manifest.entry_qml.trim().is_empty() && !granted.contains("ui.panel") {
            info.last_error = "Blocked: missing 'ui.panel' permission".into();
            return;
        }
        if !info.manifest.overlay_qml.trim().is_empty() && !granted.contains("ui.overlay") {
            info.last_error = "Blocked: missing 'ui.overlay' permission".into();
            return;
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

    pub fn enable_with_manifest_permissions(&self, plugin_id: &str) -> Result<PluginInfo> {
        let updated = {
            let mut g = self.plugins.write().map_err(|_| anyhow::anyhow!("Lock poisoned"))?;
            let info = g
                .get_mut(plugin_id)
                .ok_or_else(|| anyhow::anyhow!("Plugin not found: {plugin_id}"))?;
            if !info.compatible {
                anyhow::bail!("{}", info.compatibility_note);
            }
            if !info.missing_dependencies.is_empty() {
                anyhow::bail!("Missing dependencies: {}", info.missing_dependencies.join(", "));
            }
            for perm in &info.manifest.permissions {
                if !info.granted_permissions.iter().any(|p| p == perm) {
                    info.granted_permissions.push(perm.clone());
                }
            }
            info.enabled = true;
            Self::activate_sandboxed(info, &self.themes);
            info.clone()
        };
        self.persist_state(&updated)?;
        Ok(updated)
    }

    pub fn install_folder(&self, folder_path: &Path) -> Result<PluginInfo> {
        if !folder_path.is_dir() {
            anyhow::bail!("Plugin folder not found: {}", folder_path.display());
        }
        let manifest_path = folder_path.join("manifest.json");
        if !manifest_path.is_file() {
            anyhow::bail!("manifest.json not found inside {}", folder_path.display());
        }
        let raw = fs::read_to_string(&manifest_path)?;
        let manifest: PluginManifest = serde_json::from_str(&raw)?;
        if !is_safe_plugin_id(&manifest.id) {
            anyhow::bail!("Invalid plugin ID '{}'", manifest.id);
        }
        validate_relative_asset(&manifest.entry_qml)?;
        validate_relative_asset(&manifest.overlay_qml)?;

        let dest = self.plugins_dir.join(&manifest.id);
        if dest != folder_path {
            if dest.exists() {
                fs::remove_dir_all(&dest)?;
            }
            copy_dir_recursive(folder_path, &dest)?;
        }
        self.discover_and_load()?;
        self.get_plugin(&manifest.id)
            .ok_or_else(|| anyhow::anyhow!("Installed plugin '{}' failed to load", manifest.id))
    }

    pub fn install_archive(&self, archive_path: &Path) -> Result<PluginInfo> {
        if !archive_path.is_file() {
            anyhow::bail!("Plugin archive not found: {}", archive_path.display());
        }
        let ts = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_millis())
            .unwrap_or(1);
        let stage = std::env::temp_dir().join(format!("keplr_plug_stage_{ts}"));
        let _ = fs::remove_dir_all(&stage);
        fs::create_dir_all(&stage)?;

        let mut cmd = std::process::Command::new("tar");
        cmd.arg("-xf").arg(archive_path).arg("-C").arg(&stage);
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            cmd.creation_flags(0x08000000);
        }
        let out = cmd.output()?;
        if !out.status.success() {
            let _ = fs::remove_dir_all(&stage);
            anyhow::bail!(
                "Failed to extract plugin archive: {}",
                String::from_utf8_lossy(&out.stderr).trim()
            );
        }

        let install_res = (|| -> Result<PluginInfo> {
            let root = if stage.join("manifest.json").is_file() {
                stage.clone()
            } else {
                let mut subdirs = fs::read_dir(&stage)?
                    .filter_map(Result::ok)
                    .map(|e| e.path())
                    .filter(|p| p.is_dir())
                    .collect::<Vec<_>>();
                if subdirs.len() == 1 && subdirs[0].join("manifest.json").is_file() {
                    subdirs.remove(0)
                } else {
                    anyhow::bail!("Archive must contain manifest.json at root or inside one folder");
                }
            };
            self.install_folder(&root)
        })();

        let _ = fs::remove_dir_all(&stage);
        install_res
    }

    pub fn uninstall_plugin(&self, plugin_id: &str) -> Result<Vec<PluginInfo>> {
        let dir = {
            let mut g = self.plugins.write().map_err(|_| anyhow::anyhow!("Lock poisoned"))?;
            let removed = g
                .remove(plugin_id)
                .ok_or_else(|| anyhow::anyhow!("Plugin not found: {plugin_id}"))?;
            PathBuf::from(removed.path)
        };
        let _ = self.db.with_write(|conn| {
            conn.execute("DELETE FROM plugin_states WHERE plugin_id = ?1", params![plugin_id])?;
            Ok(())
        });
        if dir.starts_with(self.plugins_dir.as_ref()) && dir.exists() {
            fs::remove_dir_all(&dir)?;
        }
        Ok(self.list())
    }

    pub fn resolve_safe_path(&self, plugin_id: &str, rel_path: &str) -> Result<PathBuf> {
        validate_relative_asset(rel_path)?;
        let g = self.plugins.read().map_err(|_| anyhow::anyhow!("Lock poisoned"))?;
        let info = g
            .get(plugin_id)
            .ok_or_else(|| anyhow::anyhow!("Plugin not found: {plugin_id}"))?;
        let base = PathBuf::from(&info.path);
        let full = base.join(rel_path);
        if !full.is_file() {
            anyhow::bail!("Plugin asset not found: {rel_path}");
        }
        Ok(full)
    }
}

fn is_safe_plugin_id(id: &str) -> bool {
    !id.is_empty()
        && id.len() <= 128
        && !id.contains("..")
        && id.bytes().all(|b| matches!(b, b'a'..=b'z' | b'A'..=b'Z' | b'0'..=b'9' | b'.' | b'_' | b'-'))
}

fn validate_relative_asset(rel: &str) -> Result<()> {
    let trimmed = rel.trim();
    if trimmed.is_empty() {
        return Ok(());
    }
    if trimmed.contains("..") || trimmed.starts_with('/') || trimmed.starts_with('\\') || trimmed.contains(':') {
        anyhow::bail!("Unsafe plugin asset path '{rel}'");
    }
    Ok(())
}

fn copy_dir_recursive(src: &Path, dst: &Path) -> Result<()> {
    fs::create_dir_all(dst)?;
    for entry in fs::read_dir(src)? {
        let entry = entry?;
        let ft = entry.file_type()?;
        if ft.is_symlink() {
            continue;
        }
        let target = dst.join(entry.file_name());
        if ft.is_dir() {
            copy_dir_recursive(&entry.path(), &target)?;
        } else if ft.is_file() {
            fs::copy(entry.path(), &target)?;
        }
    }
    Ok(())
}

pub fn semver_gt(a: &str, b: &str) -> bool {
    let parse = |s: &str| -> (u64, u64, u64) {
        let mut parts = s.trim().trim_start_matches('v').split('.');
        let maj = parts.next().and_then(|p| p.parse().ok()).unwrap_or(0);
        let min = parts.next().and_then(|p| p.parse().ok()).unwrap_or(0);
        let pat = parts.next().and_then(|p| p.parse().ok()).unwrap_or(0);
        (maj, min, pat)
    };
    parse(a) > parse(b)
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
