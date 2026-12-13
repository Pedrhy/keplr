use directories::ProjectDirs;
use std::fs;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone)]
pub struct AppPaths {
    pub portable: bool,
    pub app_dir: PathBuf,
    pub config_dir: PathBuf,
    pub data_dir: PathBuf,
    pub cache_dir: PathBuf,
    pub thumbnail_cache_dir: PathBuf,
    pub logs_dir: PathBuf,
    pub plugins_dir: PathBuf,
    pub themes_dir: PathBuf,
    pub layouts_dir: PathBuf,
    pub recordings_dir: PathBuf,
    pub screenshots_dir: PathBuf,
    pub updates_staging_dir: PathBuf,
    pub database_path: PathBuf,
    pub settings_path: PathBuf,
    pub shortcuts_path: PathBuf,
}

impl AppPaths {
    pub fn initialize() -> Self {
        let exe_path = std::env::current_exe().unwrap_or_else(|_| PathBuf::from("."));
        let app_dir = exe_path
            .parent()
            .map(Path::to_path_buf)
            .unwrap_or_else(|| PathBuf::from("."));

        let portable = app_dir.join("portable.flag").exists()
            || std::env::args().any(|a| a == "--portable");

        let (config_dir, data_dir, cache_dir) = if let Some(custom) = std::env::var_os("KEPLR_DATA_DIR") {
            let base = PathBuf::from(custom);
            (base.join("config"), base.join("data"), base.join("cache"))
        } else if portable {
            let base = app_dir.join("data");
            (base.join("config"), base.clone(), base.join("cache"))
        } else if cfg!(windows) {
            if let Some(appdata) = std::env::var_os("APPDATA") {
                let base = PathBuf::from(appdata).join("Keplr");
                let cache = std::env::var_os("LOCALAPPDATA")
                    .map(|l| PathBuf::from(l).join("Keplr").join("cache"))
                    .unwrap_or_else(|| base.join("cache"));
                (base.clone(), base, cache)
            } else {
                let base = app_dir.join("data");
                (base.join("config"), base.clone(), base.join("cache"))
            }
        } else if let Some(proj) = ProjectDirs::from("org", "Keplr", "Keplr") {
            (
                proj.config_dir().to_path_buf(),
                proj.data_local_dir().to_path_buf(),
                proj.cache_dir().to_path_buf(),
            )
        } else {
            let base = app_dir.join("data");
            (base.join("config"), base.clone(), base.join("cache"))
        };

        let user_dirs = directories::UserDirs::new();
        let recordings_dir = user_dirs
            .as_ref()
            .and_then(|u| u.video_dir())
            .map(|v| v.join("Keplr Recordings"))
            .unwrap_or_else(|| data_dir.join("recordings"));
        let screenshots_dir = user_dirs
            .as_ref()
            .and_then(|u| u.picture_dir())
            .map(|p| p.join("Keplr Screenshots"))
            .unwrap_or_else(|| data_dir.join("screenshots"));

        let thumbnail_cache_dir = cache_dir.join("thumbnails");
        let logs_dir = data_dir.join("logs");
        let plugins_dir = data_dir.join("plugins");
        let themes_dir = config_dir.join("themes");
        let layouts_dir = config_dir.join("layouts");
        let updates_staging_dir = cache_dir.join("updates");
        let database_path = data_dir.join("keplr_library.db");
        let settings_path = config_dir.join("settings.json");
        let shortcuts_path = config_dir.join("shortcuts.json");

        for d in [
            &config_dir,
            &data_dir,
            &cache_dir,
            &thumbnail_cache_dir,
            &logs_dir,
            &plugins_dir,
            &themes_dir,
            &layouts_dir,
            &recordings_dir,
            &screenshots_dir,
            &updates_staging_dir,
        ] {
            let _ = fs::create_dir_all(d);
        }

        Self {
            portable,
            app_dir,
            config_dir,
            data_dir,
            cache_dir,
            thumbnail_cache_dir,
            logs_dir,
            plugins_dir,
            themes_dir,
            layouts_dir,
            recordings_dir,
            screenshots_dir,
            updates_staging_dir,
            database_path,
            settings_path,
            shortcuts_path,
        }
    }
}
