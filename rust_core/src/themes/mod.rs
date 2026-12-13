use anyhow::Result;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Arc, RwLock};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ThemeDefinition {
    pub id: String,
    pub name: String,
    pub kind: String, // dark | light | oled | glass-dark | glass-light | custom
    pub is_light: bool,
    pub glass_enabled: bool,
    pub panel_opacity: f64,
    #[serde(default)]
    pub transparency_percent: f64,
    pub blur_intensity: i32,
    pub corner_radius: i32,
    pub bg_base: String,
    pub bg_elevated: String,
    pub bg_surface: String,
    pub bg_hover: String,
    pub border: String,
    pub text_primary: String,
    pub text_secondary: String,
    pub text_muted: String,
    pub accent_primary: String,
    pub accent_secondary: String,
    pub gradient_start: String,
    pub gradient_end: String,
    pub gradient_angle: i32,
    pub use_gradient: bool,
    pub danger: String,
    pub success: String,
    pub warning: String,
}

pub fn effective_alpha_from_transparency(transparency_percent: f64) -> f64 {
    let pct = transparency_percent.clamp(0.0, 100.0);
    (1.0 - (pct / 100.0)).clamp(0.15, 1.0)
}

pub fn transparency_from_alpha(alpha: f64) -> f64 {
    let clamped = alpha.clamp(0.15, 1.0);
    ((1.0 - clamped) * 100.0).clamp(0.0, 100.0)
}

pub fn default_right_button_order() -> Vec<String> {
    vec![
        "audioMenu",
        "subMenu",
        "videoMenu",
        "volume",
        "pip",
        "repeat",
        "playlist",
    ]
    .into_iter()
    .map(String::from)
    .collect()
}

pub fn default_pinned_right_buttons() -> Vec<String> {
    Vec::new()
}

pub fn default_pinned_right_side() -> String {
    "right".to_string()
}

fn normalize_right_layout(l: &mut LayoutPreset) {
    let canonical = default_right_button_order();
    let mut normalized_order = Vec::with_capacity(canonical.len());
    for id in &l.right_button_order {
        if canonical.iter().any(|c| c == id) && !normalized_order.iter().any(|e| e == id) {
            normalized_order.push(id.clone());
        }
    }
    for c in &canonical {
        if !normalized_order.iter().any(|e| e == c) {
            normalized_order.push(c.clone());
        }
    }
    l.right_button_order = normalized_order;

    let mut normalized_pinned = Vec::new();
    for id in &l.pinned_right_buttons {
        if canonical.iter().any(|c| c == id) && !normalized_pinned.iter().any(|e| e == id) {
            normalized_pinned.push(id.clone());
        }
    }
    l.pinned_right_buttons = normalized_pinned;
    if l.pinned_right_side != "left" {
        l.pinned_right_side = "right".to_string();
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LayoutPreset {
    pub id: String,
    pub name: String,
    pub interface_mode: String, // standard | minimal
    pub sidebar_side: String,   // left | right
    pub playlist_visible: bool,
    pub playlist_width: i32,
    pub always_on_top: bool,
    pub toolbar_buttons: Vec<String>,
    #[serde(default = "default_right_button_order")]
    pub right_button_order: Vec<String>,
    #[serde(default = "default_pinned_right_buttons")]
    pub pinned_right_buttons: Vec<String>,
    #[serde(default = "default_pinned_right_side")]
    pub pinned_right_side: String,
}

#[derive(Clone)]
pub struct ThemeAndLayoutManager {
    themes_dir: Arc<PathBuf>,
    layouts_dir: Arc<PathBuf>,
    themes: Arc<RwLock<BTreeMap<String, ThemeDefinition>>>,
    active_theme: Arc<RwLock<ThemeDefinition>>,
    layouts: Arc<RwLock<BTreeMap<String, LayoutPreset>>>,
    active_layout: Arc<RwLock<LayoutPreset>>,
}

impl ThemeAndLayoutManager {
    pub fn initialize(
        themes_dir: &Path,
        layouts_dir: &Path,
        initial_theme_id: &str,
        initial_layout_id: &str,
    ) -> Self {
        let mut themes_map = BTreeMap::new();
        for t in Self::builtin_themes() {
            themes_map.insert(t.id.clone(), t);
        }
        if let Ok(entries) = fs::read_dir(themes_dir) {
            for e in entries.flatten() {
                let p = e.path();
                if p.extension().and_then(|s| s.to_str()) == Some("json")
                    && p.file_name().and_then(|s| s.to_str()) != Some("active_theme.json")
                {
                    if let Ok(raw) = fs::read_to_string(&p) {
                        if let Ok(t) = serde_json::from_str::<ThemeDefinition>(&raw) {
                            themes_map.insert(t.id.clone(), t);
                        }
                    }
                }
            }
        }

        let mut active_theme = themes_map
            .get(initial_theme_id)
            .cloned()
            .unwrap_or_else(|| Self::builtin_themes().remove(0));

        let active_theme_path = themes_dir.join("active_theme.json");
        if let Ok(raw) = fs::read_to_string(&active_theme_path) {
            if let Ok(mut saved) = serde_json::from_str::<ThemeDefinition>(&raw) {
                if saved.id == active_theme.id {
                    // Upgrade legacy violet/indigo or low-transparency built-in themes seamlessly
                    let is_legacy_palette = saved.bg_base.eq_ignore_ascii_case("#0A0C10")
                        || saved.bg_base.eq_ignore_ascii_case("#080A0F")
                        || saved.bg_base.eq_ignore_ascii_case("#0E0B14")
                        || saved.accent_secondary.eq_ignore_ascii_case("#8B5CF6")
                        || saved.accent_secondary.eq_ignore_ascii_case("#A78BFA");
                    if is_legacy_palette && (saved.id == "keplr-dark" || saved.id == "keplr-glass-dark" || saved.id == "keplr-custom") {
                        saved.bg_base = active_theme.bg_base.clone();
                        saved.bg_elevated = active_theme.bg_elevated.clone();
                        saved.bg_surface = active_theme.bg_surface.clone();
                        saved.bg_hover = active_theme.bg_hover.clone();
                        saved.border = active_theme.border.clone();
                        saved.text_primary = active_theme.text_primary.clone();
                        saved.text_secondary = active_theme.text_secondary.clone();
                        saved.text_muted = active_theme.text_muted.clone();
                        saved.accent_primary = active_theme.accent_primary.clone();
                        saved.accent_secondary = active_theme.accent_secondary.clone();
                        saved.gradient_start = active_theme.gradient_start.clone();
                        saved.gradient_end = active_theme.gradient_end.clone();
                        if saved.glass_enabled {
                            saved.transparency_percent = active_theme.transparency_percent;
                            saved.panel_opacity = active_theme.panel_opacity;
                            saved.blur_intensity = active_theme.blur_intensity;
                        }
                    }
                    if !saved.glass_enabled {
                        saved.transparency_percent = 0.0;
                        saved.panel_opacity = 1.0;
                    } else if saved.id == "keplr-glass-light" && is_legacy_palette {
                        saved.transparency_percent = active_theme.transparency_percent;
                        saved.panel_opacity = active_theme.panel_opacity;
                    } else if saved.transparency_percent <= 0.01 && saved.panel_opacity < 0.999 {
                        saved.transparency_percent = transparency_from_alpha(saved.panel_opacity).round();
                        saved.panel_opacity = effective_alpha_from_transparency(saved.transparency_percent);
                    } else {
                        saved.transparency_percent = saved.transparency_percent.clamp(0.0, 100.0);
                        saved.panel_opacity = effective_alpha_from_transparency(saved.transparency_percent);
                    }
                    if is_legacy_palette {
                        if let Ok(upgraded) = serde_json::to_string_pretty(&saved) {
                            let _ = fs::write(&active_theme_path, upgraded);
                        }
                    }
                    active_theme = saved;
                }
            }
        }

        let mut layouts_map = BTreeMap::new();
        for l in Self::builtin_layouts() {
            layouts_map.insert(l.id.clone(), l);
        }
        if let Ok(entries) = fs::read_dir(layouts_dir) {
            for e in entries.flatten() {
                let p = e.path();
                if p.extension().and_then(|s| s.to_str()) == Some("json")
                    && p.file_name().and_then(|s| s.to_str()) != Some("active_layout.json")
                {
                    if let Ok(raw) = fs::read_to_string(&p) {
                        if let Ok(mut l) = serde_json::from_str::<LayoutPreset>(&raw) {
                            if l.id == "compact" {
                                continue;
                            }
                            if l.interface_mode != "minimal" {
                                l.interface_mode = "standard".into();
                            }
                            normalize_right_layout(&mut l);
                            layouts_map.insert(l.id.clone(), l);
                        }
                    }
                }
            }
        }

        let norm_initial_layout = if initial_layout_id == "compact" { "standard" } else { initial_layout_id };
        let mut active_layout = layouts_map
            .get(norm_initial_layout)
            .cloned()
            .unwrap_or_else(|| Self::builtin_layouts().remove(0));

        let active_layout_path = layouts_dir.join("active_layout.json");
        if let Ok(raw) = fs::read_to_string(&active_layout_path) {
            if let Ok(mut saved) = serde_json::from_str::<LayoutPreset>(&raw) {
                if saved.interface_mode == "compact" || saved.id == "compact" {
                    saved.id = "standard".into();
                    saved.name = "Standard Mode".into();
                    saved.interface_mode = "standard".into();
                }
                if saved.id == active_layout.id {
                    if !saved.toolbar_buttons.iter().any(|b| b == "seekBack")
                        || (saved.interface_mode != "minimal"
                            && !saved.toolbar_buttons.iter().any(|b| b == "pip"))
                    {
                        saved.toolbar_buttons = active_layout.toolbar_buttons.clone();
                    }
                    normalize_right_layout(&mut saved);
                    active_layout = saved;
                }
            }
        }

        Self {
            themes_dir: Arc::new(themes_dir.to_path_buf()),
            layouts_dir: Arc::new(layouts_dir.to_path_buf()),
            themes: Arc::new(RwLock::new(themes_map)),
            active_theme: Arc::new(RwLock::new(active_theme)),
            layouts: Arc::new(RwLock::new(layouts_map)),
            active_layout: Arc::new(RwLock::new(active_layout)),
        }
    }

    pub fn builtin_themes() -> Vec<ThemeDefinition> {
        let mk = |id: &str,
                  name: &str,
                  kind: &str,
                  is_light: bool,
                  glass: bool,
                  transparency_pct: f64,
                  blur: i32,
                  radius: i32,
                  bg_base: &str,
                  bg_elevated: &str,
                  bg_surface: &str,
                  bg_hover: &str,
                  border: &str,
                  text_primary: &str,
                  text_secondary: &str,
                  text_muted: &str,
                  accent_primary: &str,
                  accent_secondary: &str,
                  use_gradient: bool| {
            let pct = transparency_pct.clamp(0.0, 100.0);
            ThemeDefinition {
                id: id.into(),
                name: name.into(),
                kind: kind.into(),
                is_light,
                glass_enabled: glass,
                panel_opacity: effective_alpha_from_transparency(pct),
                transparency_percent: pct,
                blur_intensity: blur,
                corner_radius: radius,
                bg_base: bg_base.into(),
                bg_elevated: bg_elevated.into(),
                bg_surface: bg_surface.into(),
                bg_hover: bg_hover.into(),
                border: border.into(),
                text_primary: text_primary.into(),
                text_secondary: text_secondary.into(),
                text_muted: text_muted.into(),
                accent_primary: accent_primary.into(),
                accent_secondary: accent_secondary.into(),
                gradient_start: accent_primary.into(),
                gradient_end: accent_secondary.into(),
                gradient_angle: 135,
                use_gradient,
                danger: "#EF4444".into(),
                success: "#10B981".into(),
                warning: "#F59E0B".into(),
            }
        };

        vec![
            mk("keplr-dark", "Standard Dark", "dark", false, false, 0.0, 0, 10, "#111214", "#18191C", "#202226", "#2A2D33", "#2E3138", "#F3F4F6", "#9CA3AF", "#6B7280", "#3B82F6", "#60A5FA", false),
            mk("keplr-light", "Standard Light", "light", true, false, 0.0, 0, 10, "#F3F5F9", "#FFFFFF", "#EAEFF6", "#DCE3F0", "#CCD6E5", "#111827", "#4B5563", "#7F8A9E", "#2563EB", "#0EA5E9", true),
            mk("keplr-oled", "OLED Black", "oled", false, false, 0.0, 0, 8, "#000000", "#08090B", "#111214", "#1A1C20", "#262930", "#FFFFFF", "#A1A7B3", "#6B7280", "#3B82F6", "#60A5FA", false),
            mk("keplr-glass-dark", "Liquid Glass Dark", "glass-dark", false, true, 62.0, 28, 12, "#0C0D0F", "#16181C", "#1F2227", "#2A2E35", "#32363E", "#F3F4F6", "#A1A7B3", "#6B7280", "#3B82F6", "#60A5FA", false),
            mk("keplr-glass-light", "Liquid Glass Light", "glass-light", true, true, 62.0, 24, 12, "#EEF2F7", "#F8FAFC", "#E5EBF4", "#D6DFEE", "#BCC9DE", "#0F172A", "#334155", "#64748B", "#2563EB", "#06B6D4", true),
            mk("keplr-custom", "Custom Theme", "custom", false, true, 62.0, 20, 10, "#111214", "#18191C", "#202226", "#2A2D33", "#2E3138", "#F3F4F6", "#9CA3AF", "#6B7280", "#3B82F6", "#60A5FA", false),
        ]
    }

    pub fn builtin_layouts() -> Vec<LayoutPreset> {
        let standard_tb = vec![
            "prev", "seekBack", "playPause", "stop", "seekFwd", "next",
            "audioMenu", "subMenu", "videoMenu",
            "volume", "pip", "repeat", "playlist", "fullscreen",
        ]
        .into_iter()
        .map(String::from)
        .collect::<Vec<_>>();

        let minimal_tb = vec![
            "seekBack", "playPause", "seekFwd", "volume", "fullscreen",
        ]
        .into_iter()
        .map(String::from)
        .collect::<Vec<_>>();

        vec![
            LayoutPreset {
                id: "standard".into(),
                name: "Standard Mode".into(),
                interface_mode: "standard".into(),
                sidebar_side: "right".into(),
                playlist_visible: false,
                playlist_width: 340,
                always_on_top: false,
                toolbar_buttons: standard_tb,
                right_button_order: default_right_button_order(),
                pinned_right_buttons: default_pinned_right_buttons(),
                pinned_right_side: default_pinned_right_side(),
            },
            LayoutPreset {
                id: "minimal".into(),
                name: "Minimal Mode".into(),
                interface_mode: "minimal".into(),
                sidebar_side: "right".into(),
                playlist_visible: false,
                playlist_width: 320,
                always_on_top: false,
                toolbar_buttons: minimal_tb,
                right_button_order: default_right_button_order(),
                pinned_right_buttons: default_pinned_right_buttons(),
                pinned_right_side: default_pinned_right_side(),
            },
        ]
    }

    pub fn active_theme(&self) -> ThemeDefinition {
        self.active_theme
            .read()
            .map(|g| g.clone())
            .unwrap_or_else(|_| Self::builtin_themes().remove(0))
    }

    pub fn available_themes(&self) -> Vec<ThemeDefinition> {
        self.themes.read().map(|g| g.values().cloned().collect()).unwrap_or_default()
    }

    pub fn apply_theme(&self, theme_id: &str) -> Result<ThemeDefinition> {
        let theme = self
            .themes
            .read()
            .map_err(|_| anyhow::anyhow!("Themes lock poisoned"))?
            .get(theme_id)
            .cloned()
            .ok_or_else(|| anyhow::anyhow!("Theme not found: {theme_id}"))?;
        *self.active_theme.write().map_err(|_| anyhow::anyhow!("Lock poisoned"))? = theme.clone();
        self.persist_active_theme(&theme)?;
        Ok(theme)
    }

    pub fn update_active_theme(&self, mut updated: ThemeDefinition) -> Result<ThemeDefinition> {
        let prev = self.active_theme();
        if (updated.transparency_percent - prev.transparency_percent).abs() > 0.01 {
            updated.transparency_percent = updated.transparency_percent.clamp(0.0, 100.0);
            updated.panel_opacity = effective_alpha_from_transparency(updated.transparency_percent);
        } else if (updated.panel_opacity - prev.panel_opacity).abs() > 0.001 {
            updated.panel_opacity = updated.panel_opacity.clamp(0.15, 1.0);
            updated.transparency_percent = transparency_from_alpha(updated.panel_opacity).round();
            updated.panel_opacity = effective_alpha_from_transparency(updated.transparency_percent);
        } else {
            updated.transparency_percent = updated.transparency_percent.clamp(0.0, 100.0);
            updated.panel_opacity = effective_alpha_from_transparency(updated.transparency_percent);
        }
        *self.active_theme.write().map_err(|_| anyhow::anyhow!("Lock poisoned"))? = updated.clone();
        self.persist_active_theme(&updated)?;
        Ok(updated)
    }

    pub fn save_custom_theme(&self, name: &str, mut def: ThemeDefinition) -> Result<ThemeDefinition> {
        let slug = name.trim().to_lowercase().replace(' ', "-");
        def.id = format!("custom-{slug}");
        def.name = name.trim().to_string();
        def.kind = "custom".to_string();
        let path = self.themes_dir.join(format!("{}.json", def.id));
        fs::write(path, serde_json::to_string_pretty(&def)?)?;
        self.themes.write().map_err(|_| anyhow::anyhow!("Lock"))?.insert(def.id.clone(), def.clone());
        *self.active_theme.write().map_err(|_| anyhow::anyhow!("Lock"))? = def.clone();
        self.persist_active_theme(&def)?;
        Ok(def)
    }

    pub fn export_theme(&self, dest: &Path) -> Result<()> {
        let t = self.active_theme();
        fs::write(dest, serde_json::to_string_pretty(&t)?)?;
        Ok(())
    }

    pub fn import_theme(&self, src: &Path) -> Result<ThemeDefinition> {
        let raw = fs::read_to_string(src)?;
        let mut t: ThemeDefinition = serde_json::from_str(&raw)?;
        if t.id.trim().is_empty() {
            t.id = "imported-theme".into();
        }
        let path = self.themes_dir.join(format!("{}.json", t.id));
        fs::write(path, serde_json::to_string_pretty(&t)?)?;
        self.themes.write().map_err(|_| anyhow::anyhow!("Lock"))?.insert(t.id.clone(), t.clone());
        *self.active_theme.write().map_err(|_| anyhow::anyhow!("Lock"))? = t.clone();
        self.persist_active_theme(&t)?;
        Ok(t)
    }

    pub fn register_plugin_theme(&self, t: ThemeDefinition) -> Result<()> {
        self.themes.write().map_err(|_| anyhow::anyhow!("Lock"))?.insert(t.id.clone(), t);
        Ok(())
    }

    fn persist_active_theme(&self, t: &ThemeDefinition) -> Result<()> {
        fs::write(self.themes_dir.join("active_theme.json"), serde_json::to_string_pretty(t)?)?;
        Ok(())
    }

    pub fn active_layout(&self) -> LayoutPreset {
        self.active_layout
            .read()
            .map(|g| g.clone())
            .unwrap_or_else(|_| Self::builtin_layouts().remove(0))
    }

    pub fn available_layouts(&self) -> Vec<LayoutPreset> {
        self.layouts.read().map(|g| g.values().cloned().collect()).unwrap_or_default()
    }

    pub fn apply_layout(&self, layout_id: &str) -> Result<LayoutPreset> {
        let target_id = if layout_id == "compact" { "standard" } else { layout_id };
        let layout = self
            .layouts
            .read()
            .map_err(|_| anyhow::anyhow!("Lock"))?
            .get(target_id)
            .cloned()
            .ok_or_else(|| anyhow::anyhow!("Layout not found: {layout_id}"))?;
        *self.active_layout.write().map_err(|_| anyhow::anyhow!("Lock"))? = layout.clone();
        self.persist_active_layout(&layout)?;
        Ok(layout)
    }

    pub fn update_active_layout(&self, mut layout: LayoutPreset) -> Result<LayoutPreset> {
        if layout.interface_mode != "minimal" {
            layout.interface_mode = "standard".into();
        }
        if layout.id == "compact" {
            layout.id = "standard".into();
        }
        normalize_right_layout(&mut layout);
        *self.active_layout.write().map_err(|_| anyhow::anyhow!("Lock"))? = layout.clone();
        self.persist_active_layout(&layout)?;
        Ok(layout)
    }

    pub fn save_custom_layout(&self, name: &str, mut layout: LayoutPreset) -> Result<LayoutPreset> {
        let slug = name.trim().to_lowercase().replace(' ', "-");
        layout.id = format!("custom-{slug}");
        layout.name = name.trim().to_string();
        fs::write(
            self.layouts_dir.join(format!("{}.json", layout.id)),
            serde_json::to_string_pretty(&layout)?,
        )?;
        self.layouts.write().map_err(|_| anyhow::anyhow!("Lock"))?.insert(layout.id.clone(), layout.clone());
        *self.active_layout.write().map_err(|_| anyhow::anyhow!("Lock"))? = layout.clone();
        self.persist_active_layout(&layout)?;
        Ok(layout)
    }

    pub fn restore_default_layout(&self) -> Result<LayoutPreset> {
        let _ = fs::remove_file(self.layouts_dir.join("active_layout.json"));
        self.apply_layout("standard")
    }

    fn persist_active_layout(&self, l: &LayoutPreset) -> Result<()> {
        fs::write(self.layouts_dir.join("active_layout.json"), serde_json::to_string_pretty(l)?)?;
        Ok(())
    }
}
