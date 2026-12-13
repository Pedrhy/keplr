use std::path::{Path, PathBuf};

/// Resolves an external executable such as `ffmpeg` or `ffprobe`:
/// 1. User-configured override path (if non-empty and exists)
/// 2. Sibling next to Keplr executable
/// 3. System PATH
pub fn resolve_binary(configured: &str, app_dir: &Path, name: &str) -> Option<PathBuf> {
    if !configured.trim().is_empty() {
        let p = PathBuf::from(configured.trim());
        if p.is_file() {
            return Some(p);
        }
    }

    #[cfg(windows)]
    let exe_name = if name.ends_with(".exe") {
        name.to_string()
    } else {
        format!("{name}.exe")
    };
    #[cfg(not(windows))]
    let exe_name = name.to_string();

    let local = app_dir.join(&exe_name);
    if local.is_file() {
        return Some(local);
    }

    if let Ok(path_var) = std::env::var("PATH") {
        for dir in std::env::split_paths(&path_var) {
            let candidate = dir.join(&exe_name);
            if candidate.is_file() {
                return Some(candidate);
            }
        }
    }
    None
}
