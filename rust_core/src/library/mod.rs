use crate::app::paths::AppPaths;
use crate::database::Database;
use crate::events::EventBus;
use crate::settings::SettingsStore;
use crate::thumbnails::ThumbnailService;
use crate::utils::ffmpeg::resolve_binary;
use anyhow::Result;
use chrono::Utc;
use rusqlite::{params, types::Value as SqlValue};
use serde::{Deserialize, Serialize};
use std::collections::VecDeque;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use tokio::process::Command;
use tokio::runtime::Handle;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MediaFolder {
    pub id: i64,
    pub path: String,
    pub added_at: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MediaItem {
    pub id: i64,
    pub path: String,
    pub folder_id: i64,
    pub title: String,
    pub media_type: String, // video | audio
    pub duration_sec: f64,
    pub width: i64,
    pub height: i64,
    pub video_codec: String,
    pub audio_codec: String,
    pub file_size: i64,
    pub thumbnail_path: String,
    pub resume_sec: f64,
    pub is_favorite: bool,
    pub play_count: i64,
    pub last_played_at: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MediaCollection {
    pub id: i64,
    pub name: String,
    pub item_count: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LibraryScanProgress {
    pub scanning: bool,
    pub scanned: usize,
    pub added: usize,
    pub current_file: String,
}

const VIDEO_EXTS: &[&str] = &[
    "mp4", "mkv", "avi", "mov", "webm", "wmv", "flv", "m4v", "ts", "m2ts", "mts", "mpg", "mpeg", "ogv", "3gp",
];
const AUDIO_EXTS: &[&str] = &[
    "mp3", "flac", "aac", "ogg", "opus", "wav", "m4a", "wma", "alac", "ape", "wv", "aiff",
];

#[derive(Clone)]
pub struct MediaLibraryManager {
    db: Database,
    settings: SettingsStore,
    paths: AppPaths,
    thumbnails: ThumbnailService,
    events: EventBus,
    rt: Handle,
    scanning: Arc<AtomicBool>,
    cancel_scan: Arc<AtomicBool>,
}

impl MediaLibraryManager {
    pub fn new(
        events: EventBus,
        rt: Handle,
        db: Database,
        settings: SettingsStore,
        paths: AppPaths,
        thumbnails: ThumbnailService,
    ) -> Self {
        Self {
            db,
            settings,
            paths,
            thumbnails,
            events,
            rt,
            scanning: Arc::new(AtomicBool::new(false)),
            cancel_scan: Arc::new(AtomicBool::new(false)),
        }
    }

    pub fn list_folders(&self) -> Result<Vec<MediaFolder>> {
        self.db.with_read(|conn| {
            let mut stmt = conn.prepare("SELECT id, path, added_at FROM media_folders ORDER BY path ASC")?;
            let rows = stmt.query_map([], |r| {
                Ok(MediaFolder {
                    id: r.get(0)?,
                    path: r.get(1)?,
                    added_at: r.get(2)?,
                })
            })?;
            Ok(rows.filter_map(Result::ok).collect())
        })
    }

    pub fn add_folder(&self, path: &str) -> Result<i64> {
        let now = Utc::now().timestamp();
        self.db.with_write(|conn| {
            conn.execute(
                "INSERT OR IGNORE INTO media_folders(path, added_at) VALUES (?1, ?2)",
                params![path, now],
            )?;
            let id: i64 = conn.query_row(
                "SELECT id FROM media_folders WHERE path = ?1",
                params![path],
                |r| r.get(0),
            )?;
            Ok(id)
        })
    }

    pub fn remove_folder(&self, id: i64) -> Result<()> {
        self.db.with_write(|conn| {
            conn.execute("DELETE FROM media_folders WHERE id = ?1", params![id])?;
            Ok(())
        })
    }

    pub fn cancel_scan(&self) {
        self.cancel_scan.store(true, Ordering::SeqCst);
    }

    pub fn start_scan(&self) -> Result<()> {
        if self.scanning.swap(true, Ordering::SeqCst) {
            return Ok(());
        }
        self.cancel_scan.store(false, Ordering::SeqCst);
        let mgr = self.clone();
        self.rt.spawn(async move {
            mgr.run_scan_async().await;
            mgr.scanning.store(false, Ordering::SeqCst);
        });
        Ok(())
    }

    async fn run_scan_async(&self) {
        let folders = self.list_folders().unwrap_or_default();
        let ffprobe_cfg = self.settings.get_str("advanced.ffprobePath", "");
        let ffprobe_bin = resolve_binary(&ffprobe_cfg, &self.paths.app_dir, "ffprobe");
        let extract_thumbs = self.settings.get_bool("library.extractThumbnails", true);

        let mut scanned = 0usize;
        let mut added = 0usize;

        for folder in folders {
            if self.cancel_scan.load(Ordering::Relaxed) {
                break;
            }
            let mut queue = VecDeque::new();
            queue.push_back(PathBuf::from(&folder.path));

            while let Some(dir) = queue.pop_front() {
                if self.cancel_scan.load(Ordering::Relaxed) {
                    break;
                }
                let Ok(entries) = std::fs::read_dir(&dir) else { continue };
                for entry in entries.flatten() {
                    if self.cancel_scan.load(Ordering::Relaxed) {
                        break;
                    }
                    let path = entry.path();
                    if path.is_dir() {
                        queue.push_back(path);
                        continue;
                    }
                    let ext = path
                        .extension()
                        .and_then(|s| s.to_str())
                        .map(|s| s.to_ascii_lowercase())
                        .unwrap_or_default();
                    let media_type = if VIDEO_EXTS.contains(&ext.as_str()) {
                        "video"
                    } else if AUDIO_EXTS.contains(&ext.as_str()) {
                        "audio"
                    } else {
                        continue;
                    };

                    scanned += 1;
                    let path_str = path.to_string_lossy().into_owned();
                    let meta = std::fs::metadata(&path).ok();
                    let file_size = meta.as_ref().map(|m| m.len() as i64).unwrap_or(0);
                    let mtime = meta
                        .as_ref()
                        .and_then(|m| m.modified().ok())
                        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                        .map(|d| d.as_secs() as i64)
                        .unwrap_or(0);

                    // Skip if unchanged
                    let unchanged = self
                        .db
                        .with_read(|conn| {
                            let res: rusqlite::Result<i64> = conn.query_row(
                                "SELECT mtime FROM media_items WHERE path = ?1",
                                params![path_str],
                                |r| r.get(0),
                            );
                            Ok(res.ok() == Some(mtime))
                        })
                        .unwrap_or(false);
                    if unchanged {
                        continue;
                    }

                    let mut dur = 0.0;
                    let mut w = 0i64;
                    let mut h = 0i64;
                    let mut vcodec = String::new();
                    let mut acodec = String::new();
                    if let Some(ref fp) = ffprobe_bin {
                        if let Some((d, vw, vh, vc, ac)) = probe_media(fp, &path).await {
                            dur = d;
                            w = vw;
                            h = vh;
                            vcodec = vc;
                            acodec = ac;
                        }
                    }

                    let mut thumb_path = String::new();
                    if extract_thumbs && media_type == "video" {
                        let seek_t = if dur > 10.0 { dur * 0.15 } else { 1.0 };
                        if let Ok(tp) = self.thumbnails.get_or_generate(path_str.clone(), seek_t).await {
                            thumb_path = tp;
                        }
                    }

                    let title = path
                        .file_stem()
                        .and_then(|s| s.to_str())
                        .unwrap_or("Media")
                        .to_string();
                    let now = Utc::now().timestamp();
                    let _ = self.db.with_write(|conn| {
                        conn.execute(
                            "INSERT INTO media_items(
                                path, folder_id, title, media_type, duration_sec, width, height,
                                video_codec, audio_codec, file_size, mtime, thumbnail_path, added_at
                             ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)
                             ON CONFLICT(path) DO UPDATE SET
                                duration_sec = excluded.duration_sec,
                                width = excluded.width,
                                height = excluded.height,
                                video_codec = excluded.video_codec,
                                audio_codec = excluded.audio_codec,
                                file_size = excluded.file_size,
                                mtime = excluded.mtime,
                                thumbnail_path = CASE WHEN excluded.thumbnail_path != '' THEN excluded.thumbnail_path ELSE media_items.thumbnail_path END",
                            params![
                                path_str, folder.id, title, media_type, dur, w, h,
                                vcodec, acodec, file_size, mtime, thumb_path, now
                            ],
                        )?;
                        Ok(())
                    });
                    added += 1;

                    self.events.emit(
                        "library://scan-progress",
                        &LibraryScanProgress {
                            scanning: true,
                            scanned,
                            added,
                            current_file: title,
                        },
                    );
                }
            }
        }

        self.events.emit(
            "library://scan-progress",
            &LibraryScanProgress {
                scanning: false,
                scanned,
                added,
                current_file: String::new(),
            },
        );
    }

    pub fn query_items(
        &self,
        search: &str,
        filter: &str, // all | video | audio | favorites | continue | recent
        collection_id: Option<i64>,
        limit: i64,
        offset: i64,
    ) -> Result<Vec<MediaItem>> {
        self.db.with_read(|conn| {
            let mut where_clauses = Vec::new();
            let mut bind: Vec<SqlValue> = Vec::new();
            let mut joins = String::new();

            if let Some(cid) = collection_id {
                joins.push_str(" JOIN collection_items ci ON ci.media_id = m.id ");
                bind.push(SqlValue::Integer(cid));
                where_clauses.push(format!("ci.collection_id = ?{}", bind.len()));
            }
            match filter {
                "video" => where_clauses.push("m.media_type = 'video'".into()),
                "audio" => where_clauses.push("m.media_type = 'audio'".into()),
                "favorites" => where_clauses.push("m.is_favorite = 1".into()),
                "continue" => where_clauses.push(
                    "EXISTS (SELECT 1 FROM playback_history h WHERE h.media_path = m.path AND h.position_sec > 10 AND (h.duration_sec <= 0 OR h.position_sec < h.duration_sec - 15))".into()
                ),
                "recent" => where_clauses.push("EXISTS (SELECT 1 FROM playback_history h WHERE h.media_path = m.path)".into()),
                _ => {}
            }

            let st = search.trim();
            if !st.is_empty() {
                let tokens: Vec<String> = st
                    .split_whitespace()
                    .map(|t| format!("\"{}\"*", t.replace('"', "")))
                    .collect();
                if !tokens.is_empty() {
                    joins.push_str(" JOIN media_items_fts f ON f.rowid = m.id ");
                    bind.push(SqlValue::Text(tokens.join(" AND ")));
                    where_clauses.push(format!("media_items_fts MATCH ?{}", bind.len()));
                }
            }

            let where_sql = if where_clauses.is_empty() {
                String::new()
            } else {
                format!("WHERE {}", where_clauses.join(" AND "))
            };
            let order_sql = if filter == "continue" || filter == "recent" {
                "ORDER BY COALESCE((SELECT h.last_played_at FROM playback_history h WHERE h.media_path = m.path), m.last_played_at) DESC"
            } else {
                "ORDER BY m.title COLLATE NOCASE ASC"
            };

            let lim_i = bind.len() + 1;
            let off_i = bind.len() + 2;
            let sql = format!(
                "SELECT m.id, m.path, m.folder_id, m.title, m.media_type, m.duration_sec,
                        m.width, m.height, m.video_codec, m.audio_codec, m.file_size,
                        m.thumbnail_path,
                        COALESCE((SELECT h.position_sec FROM playback_history h WHERE h.media_path = m.path), m.resume_sec),
                        m.is_favorite,
                        COALESCE((SELECT h.play_count FROM playback_history h WHERE h.media_path = m.path), m.play_count),
                        COALESCE((SELECT h.last_played_at FROM playback_history h WHERE h.media_path = m.path), m.last_played_at)
                 FROM media_items m {joins} {where_sql} {order_sql} LIMIT ?{lim_i} OFFSET ?{off_i}"
            );
            bind.push(SqlValue::Integer(limit.clamp(1, 500)));
            bind.push(SqlValue::Integer(offset.max(0)));

            let mut stmt = conn.prepare(&sql)?;
            let rows = stmt.query_map(rusqlite::params_from_iter(bind.iter()), |r| {
                Ok(MediaItem {
                    id: r.get(0)?,
                    path: r.get(1)?,
                    folder_id: r.get(2)?,
                    title: r.get(3)?,
                    media_type: r.get(4)?,
                    duration_sec: r.get(5)?,
                    width: r.get(6)?,
                    height: r.get(7)?,
                    video_codec: r.get(8)?,
                    audio_codec: r.get(9)?,
                    file_size: r.get(10)?,
                    thumbnail_path: r.get(11)?,
                    resume_sec: r.get(12)?,
                    is_favorite: r.get::<_, i64>(13)? != 0,
                    play_count: r.get(14)?,
                    last_played_at: r.get(15)?,
                })
            })?;
            Ok(rows.filter_map(Result::ok).collect())
        })
    }

    pub fn toggle_favorite(&self, media_id: i64) -> Result<bool> {
        self.db.with_write(|conn| {
            conn.execute(
                "UPDATE media_items SET is_favorite = CASE WHEN is_favorite = 0 THEN 1 ELSE 0 END WHERE id = ?1",
                params![media_id],
            )?;
            let fav: i64 = conn.query_row("SELECT is_favorite FROM media_items WHERE id = ?1", params![media_id], |r| r.get(0))?;
            Ok(fav != 0)
        })
    }

    pub fn list_collections(&self) -> Result<Vec<MediaCollection>> {
        self.db.with_read(|conn| {
            let mut stmt = conn.prepare(
                "SELECT c.id, c.name, COUNT(ci.media_id)
                 FROM collections c LEFT JOIN collection_items ci ON ci.collection_id = c.id
                 GROUP BY c.id ORDER BY c.name COLLATE NOCASE ASC",
            )?;
            let rows = stmt.query_map([], |r| {
                Ok(MediaCollection {
                    id: r.get(0)?,
                    name: r.get(1)?,
                    item_count: r.get(2)?,
                })
            })?;
            Ok(rows.filter_map(Result::ok).collect())
        })
    }

    pub fn create_collection(&self, name: &str) -> Result<i64> {
        let now = Utc::now().timestamp();
        self.db.with_write(|conn| {
            conn.execute(
                "INSERT OR IGNORE INTO collections(name, created_at) VALUES (?1, ?2)",
                params![name.trim(), now],
            )?;
            let id: i64 = conn.query_row("SELECT id FROM collections WHERE name = ?1", params![name.trim()], |r| r.get(0))?;
            Ok(id)
        })
    }

    pub fn add_to_collection(&self, collection_id: i64, media_id: i64) -> Result<()> {
        self.db.with_write(|conn| {
            conn.execute(
                "INSERT OR IGNORE INTO collection_items(collection_id, media_id) VALUES (?1, ?2)",
                params![collection_id, media_id],
            )?;
            Ok(())
        })
    }
}

async fn probe_media(ffprobe: &Path, file: &Path) -> Option<(f64, i64, i64, String, String)> {
    let mut cmd = Command::new(ffprobe);
    cmd.args([
        "-v",
        "quiet",
        "-print_format",
        "json",
        "-show_format",
        "-show_streams",
        &file.to_string_lossy(),
    ])
    .stdout(Stdio::piped())
    .stderr(Stdio::null());

    #[cfg(windows)]
    {
        const CREATE_NO_WINDOW: u32 = 0x08000000;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }

    let output = tokio::time::timeout(std::time::Duration::from_secs(5), cmd.output())
        .await
        .ok()?
        .ok()?;
    if !output.status.success() {
        return None;
    }
    let val: serde_json::Value = serde_json::from_slice(&output.stdout).ok()?;
    let dur = val
        .get("format")
        .and_then(|f| f.get("duration"))
        .and_then(|d| d.as_str())
        .and_then(|s| s.parse::<f64>().ok())
        .unwrap_or(0.0);
    let mut w = 0i64;
    let mut h = 0i64;
    let mut vc = String::new();
    let mut ac = String::new();
    if let Some(streams) = val.get("streams").and_then(|s| s.as_array()) {
        for s in streams {
            let kind = s.get("codec_type").and_then(|v| v.as_str()).unwrap_or("");
            if kind == "video" && vc.is_empty() {
                vc = s.get("codec_name").and_then(|v| v.as_str()).unwrap_or("").to_string();
                w = s.get("width").and_then(|v| v.as_i64()).unwrap_or(0);
                h = s.get("height").and_then(|v| v.as_i64()).unwrap_or(0);
            } else if kind == "audio" && ac.is_empty() {
                ac = s.get("codec_name").and_then(|v| v.as_str()).unwrap_or("").to_string();
            }
        }
    }
    Some((dur, w, h, vc, ac))
}
