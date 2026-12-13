use std::path::Path;

const SUBTITLE_EXTS: &[&str] = &["srt", "ass", "ssa", "vtt", "sub", "idx"];

/// Discovers sidecar subtitle files next to a local media file or in a `Subtitles/` subfolder.
pub fn find_local_subtitles(media_path: &str) -> Vec<String> {
    let p = Path::new(media_path);
    let Some(parent) = p.parent() else { return Vec::new() };
    let stem = p
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();

    let mut found = Vec::new();
    let search_dirs = [parent.to_path_buf(), parent.join("Subtitles"), parent.join("Subs")];
    for dir in search_dirs {
        let Ok(entries) = std::fs::read_dir(&dir) else { continue };
        for entry in entries.flatten() {
            let ep = entry.path();
            if !ep.is_file() {
                continue;
            }
            let ext = ep
                .extension()
                .and_then(|s| s.to_str())
                .map(|s| s.to_ascii_lowercase())
                .unwrap_or_default();
            if !SUBTITLE_EXTS.contains(&ext.as_str()) {
                continue;
            }
            let name = ep
                .file_stem()
                .and_then(|s| s.to_str())
                .unwrap_or("")
                .to_ascii_lowercase();
            if stem.is_empty() || name.starts_with(&stem) || dir != parent {
                found.push(ep.to_string_lossy().into_owned());
            }
        }
    }
    found
}
