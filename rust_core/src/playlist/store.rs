use crate::database::Database;
use crate::playlist::parsers::{
    format_m3u8, format_pls, format_xspf, parse_m3u_stream, parse_pls_stream, parse_xspf_stream,
    ParsedPlaylistEntry,
};
use anyhow::Result;
use chrono::Utc;
use rusqlite::{params, types::Value as SqlValue};
use serde::{Deserialize, Serialize};
use std::fs::File;
use std::io::{BufReader, Cursor};
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlaylistSummary {
    pub id: i64,
    pub name: String,
    pub folder: String,
    pub source_url: String,
    pub kind: String,
    pub item_count: i64,
    pub updated_at: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlaylistItem {
    pub id: i64,
    pub playlist_id: i64,
    pub position: i64,
    pub title: String,
    pub url: String,
    pub duration_sec: f64,
    pub group_title: String,
    pub tvg_id: String,
    pub tvg_name: String,
    pub tvg_logo: String,
    pub user_agent: String,
    pub referrer: String,
    pub is_favorite: bool,
    pub play_count: i64,
    pub last_played_at: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlaylistPage {
    pub total: i64,
    pub offset: i64,
    pub items: Vec<PlaylistItem>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlaylistQuery {
    pub playlist_id: Option<i64>,
    pub search: String,
    pub group: String,
    pub favorites_only: bool,
    pub recent_only: bool,
    pub sort_by: String, // position | title | recent
    pub offset: i64,
    pub limit: i64,
}

#[derive(Clone)]
pub struct PlaylistStore {
    db: Database,
}

impl PlaylistStore {
    pub fn new(db: Database) -> Self {
        Self { db }
    }

    pub fn list_playlists(&self) -> Result<Vec<PlaylistSummary>> {
        self.db.with_read(|conn| {
            let mut stmt = conn.prepare(
                "SELECT id, name, folder, source_url, kind, item_count, updated_at
                 FROM playlists ORDER BY folder ASC, name ASC",
            )?;
            let rows = stmt.query_map([], |r| {
                Ok(PlaylistSummary {
                    id: r.get(0)?,
                    name: r.get(1)?,
                    folder: r.get(2)?,
                    source_url: r.get(3)?,
                    kind: r.get(4)?,
                    item_count: r.get(5)?,
                    updated_at: r.get(6)?,
                })
            })?;
            Ok(rows.filter_map(Result::ok).collect())
        })
    }

    pub fn create_playlist(&self, name: &str, folder: &str, source_url: &str, kind: &str) -> Result<i64> {
        let now = Utc::now().timestamp();
        self.db.with_write(|conn| {
            conn.execute(
                "INSERT INTO playlists(name, folder, source_url, kind, item_count, created_at, updated_at)
                 VALUES (?1, ?2, ?3, ?4, 0, ?5, ?5)",
                params![name, folder, source_url, kind, now],
            )?;
            Ok(conn.last_insert_rowid())
        })
    }

    pub fn delete_playlist(&self, playlist_id: i64) -> Result<()> {
        self.db.with_write(|conn| {
            conn.execute("DELETE FROM playlists WHERE id = ?1", params![playlist_id])?;
            Ok(())
        })
    }

    pub fn rename_playlist(&self, playlist_id: i64, new_name: &str, folder: &str) -> Result<()> {
        let now = Utc::now().timestamp();
        self.db.with_write(|conn| {
            conn.execute(
                "UPDATE playlists SET name = ?1, folder = ?2, updated_at = ?3 WHERE id = ?4",
                params![new_name, folder, now, playlist_id],
            )?;
            Ok(())
        })
    }

    pub fn insert_entries_batched<F>(
        &self,
        playlist_id: i64,
        entries: &[ParsedPlaylistEntry],
        cancel: &AtomicBool,
        mut on_progress: F,
    ) -> Result<usize>
    where
        F: FnMut(usize),
    {
        const BATCH: usize = 2500;
        let mut inserted = 0usize;
        let mut base_pos: i64 = self.db.with_read(|conn| {
            let p: i64 = conn.query_row(
                "SELECT COALESCE(MAX(position), -1) + 1 FROM playlist_items WHERE playlist_id = ?1",
                params![playlist_id],
                |r| r.get(0),
            )?;
            Ok(p)
        })?;

        for chunk in entries.chunks(BATCH) {
            if cancel.load(Ordering::Relaxed) {
                break;
            }
            self.db.with_write(|conn| {
                let tx = conn.transaction()?;
                {
                    let mut stmt = tx.prepare_cached(
                        "INSERT INTO playlist_items(
                            playlist_id, position, title, url, duration_sec,
                            group_title, tvg_id, tvg_name, tvg_logo, user_agent, referrer
                         ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
                    )?;
                    for e in chunk {
                        stmt.execute(params![
                            playlist_id,
                            base_pos,
                            e.title,
                            e.url,
                            e.duration_sec,
                            e.group_title,
                            e.tvg_id,
                            e.tvg_name,
                            e.tvg_logo,
                            e.user_agent,
                            e.referrer
                        ])?;
                        base_pos += 1;
                    }
                }
                tx.commit()?;
                Ok(())
            })?;
            inserted += chunk.len();
            on_progress(inserted);
        }

        let now = Utc::now().timestamp();
        self.db.with_write(|conn| {
            conn.execute(
                "UPDATE playlists SET item_count = (SELECT COUNT(*) FROM playlist_items WHERE playlist_id = ?1), updated_at = ?2 WHERE id = ?1",
                params![playlist_id, now],
            )?;
            Ok(())
        })?;
        Ok(inserted)
    }

    pub fn import_from_file<F>(
        &self,
        path: &Path,
        name: Option<&str>,
        folder: &str,
        kind: &str,
        cancel: Arc<AtomicBool>,
        mut on_progress: F,
    ) -> Result<(i64, usize)>
    where
        F: FnMut(usize),
    {
        let pl_name = name
            .map(str::to_string)
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| {
                path.file_stem()
                    .and_then(|s| s.to_str())
                    .unwrap_or("Imported Playlist")
                    .to_string()
            });

        let ext = path
            .extension()
            .and_then(|s| s.to_str())
            .unwrap_or("m3u")
            .to_ascii_lowercase();

        let pl_id = self.create_playlist(&pl_name, folder, &path.to_string_lossy(), kind)?;
        let file = File::open(path)?;
        let mut batch: Vec<ParsedPlaylistEntry> = Vec::with_capacity(2500);
        let mut total_inserted = 0usize;

        let mut flush = |entries: &mut Vec<ParsedPlaylistEntry>| -> Result<()> {
            if entries.is_empty() {
                return Ok(());
            }
            let n = self.insert_entries_batched(pl_id, entries, &cancel, |_| {})?;
            total_inserted += n;
            entries.clear();
            on_progress(total_inserted);
            Ok(())
        };

        let parse_res = match ext.as_str() {
            "pls" => parse_pls_stream(file, |entry| {
                if cancel.load(Ordering::Relaxed) {
                    return false;
                }
                batch.push(entry);
                if batch.len() >= 2500 {
                    let _ = flush(&mut batch);
                }
                true
            }),
            "xspf" => parse_xspf_stream(BufReader::new(file), |entry| {
                if cancel.load(Ordering::Relaxed) {
                    return false;
                }
                batch.push(entry);
                if batch.len() >= 2500 {
                    let _ = flush(&mut batch);
                }
                true
            }),
            _ => parse_m3u_stream(file, |entry| {
                if cancel.load(Ordering::Relaxed) {
                    return false;
                }
                batch.push(entry);
                if batch.len() >= 2500 {
                    let _ = flush(&mut batch);
                }
                true
            }),
        };

        parse_res?;
        flush(&mut batch)?;
        Ok((pl_id, total_inserted))
    }

    pub fn import_from_bytes<F>(
        &self,
        bytes: &[u8],
        name: &str,
        folder: &str,
        source_url: &str,
        kind: &str,
        ext_hint: &str,
        cancel: Arc<AtomicBool>,
        mut on_progress: F,
    ) -> Result<(i64, usize)>
    where
        F: FnMut(usize),
    {
        let pl_id = self.create_playlist(name, folder, source_url, kind)?;
        let mut batch: Vec<ParsedPlaylistEntry> = Vec::with_capacity(2500);
        let mut total_inserted = 0usize;

        let mut flush = |entries: &mut Vec<ParsedPlaylistEntry>| -> Result<()> {
            if entries.is_empty() {
                return Ok(());
            }
            let n = self.insert_entries_batched(pl_id, entries, &cancel, |_| {})?;
            total_inserted += n;
            entries.clear();
            on_progress(total_inserted);
            Ok(())
        };

        let cur = Cursor::new(bytes);
        match ext_hint.to_ascii_lowercase().as_str() {
            "pls" => {
                parse_pls_stream(cur, |e| {
                    if cancel.load(Ordering::Relaxed) { return false; }
                    batch.push(e);
                    if batch.len() >= 2500 { let _ = flush(&mut batch); }
                    true
                })?;
            }
            "xspf" => {
                parse_xspf_stream(cur, |e| {
                    if cancel.load(Ordering::Relaxed) { return false; }
                    batch.push(e);
                    if batch.len() >= 2500 { let _ = flush(&mut batch); }
                    true
                })?;
            }
            _ => {
                parse_m3u_stream(cur, |e| {
                    if cancel.load(Ordering::Relaxed) { return false; }
                    batch.push(e);
                    if batch.len() >= 2500 { let _ = flush(&mut batch); }
                    true
                })?;
            }
        }
        flush(&mut batch)?;
        Ok((pl_id, total_inserted))
    }

    pub fn add_single_item(&self, playlist_id: i64, entry: ParsedPlaylistEntry) -> Result<i64> {
        self.insert_entries_batched(playlist_id, &[entry], &AtomicBool::new(false), |_| {})?;
        self.db.with_read(|conn| {
            let id: i64 = conn.query_row(
                "SELECT id FROM playlist_items WHERE playlist_id = ?1 ORDER BY id DESC LIMIT 1",
                params![playlist_id],
                |r| r.get(0),
            )?;
            Ok(id)
        })
    }

    pub fn query_page(&self, q: &PlaylistQuery) -> Result<PlaylistPage> {
        self.db.with_read(|conn| {
            let mut where_clauses = Vec::new();
            let mut bind_vals: Vec<SqlValue> = Vec::new();

            if let Some(pid) = q.playlist_id {
                bind_vals.push(SqlValue::Integer(pid));
                where_clauses.push(format!("p.playlist_id = ?{}", bind_vals.len()));
            }
            if !q.group.trim().is_empty() && q.group != "All" {
                bind_vals.push(SqlValue::Text(q.group.trim().to_string()));
                where_clauses.push(format!("p.group_title = ?{}", bind_vals.len()));
            }
            if q.favorites_only {
                where_clauses.push("p.is_favorite = 1".to_string());
            }
            if q.recent_only {
                where_clauses.push("p.last_played_at > 0".to_string());
            }

            let search_trimmed = q.search.trim();
            let mut join_fts = "";
            if !search_trimmed.is_empty() {
                // Build safe FTS5 prefix query
                let tokens: Vec<String> = search_trimmed
                    .split_whitespace()
                    .map(|t| format!("\"{}\"*", t.replace('"', "")))
                    .collect();
                if !tokens.is_empty() {
                    join_fts = "JOIN playlist_items_fts f ON f.rowid = p.id";
                    bind_vals.push(SqlValue::Text(tokens.join(" AND ")));
                    where_clauses.push(format!("playlist_items_fts MATCH ?{}", bind_vals.len()));
                }
            }

            let where_sql = if where_clauses.is_empty() {
                String::new()
            } else {
                format!("WHERE {}", where_clauses.join(" AND "))
            };

            let order_sql = match q.sort_by.as_str() {
                "title" => "ORDER BY p.title COLLATE NOCASE ASC",
                "recent" => "ORDER BY p.last_played_at DESC, p.position ASC",
                "duration" => "ORDER BY p.duration_sec DESC",
                _ => "ORDER BY p.position ASC, p.id ASC",
            };

            let count_sql = format!("SELECT COUNT(*) FROM playlist_items p {join_fts} {where_sql}");
            let total: i64 = conn.query_row(
                &count_sql,
                rusqlite::params_from_iter(bind_vals.iter()),
                |r| r.get(0),
            )?;

            let limit_idx = bind_vals.len() + 1;
            let offset_idx = bind_vals.len() + 2;
            let page_sql = format!(
                "SELECT p.id, p.playlist_id, p.position, p.title, p.url, p.duration_sec,
                        p.group_title, p.tvg_id, p.tvg_name, p.tvg_logo, p.user_agent,
                        p.referrer, p.is_favorite, p.play_count, p.last_played_at
                 FROM playlist_items p {join_fts} {where_sql} {order_sql}
                 LIMIT ?{limit_idx} OFFSET ?{offset_idx}"
            );

            let mut full_params = bind_vals;
            full_params.push(SqlValue::Integer(q.limit.clamp(1, 500)));
            full_params.push(SqlValue::Integer(q.offset.max(0)));

            let mut stmt = conn.prepare(&page_sql)?;
            let rows = stmt.query_map(rusqlite::params_from_iter(full_params.iter()), |r| {
                Ok(PlaylistItem {
                    id: r.get(0)?,
                    playlist_id: r.get(1)?,
                    position: r.get(2)?,
                    title: r.get(3)?,
                    url: r.get(4)?,
                    duration_sec: r.get(5)?,
                    group_title: r.get(6)?,
                    tvg_id: r.get(7)?,
                    tvg_name: r.get(8)?,
                    tvg_logo: r.get(9)?,
                    user_agent: r.get(10)?,
                    referrer: r.get(11)?,
                    is_favorite: r.get::<_, i64>(12)? != 0,
                    play_count: r.get(13)?,
                    last_played_at: r.get(14)?,
                })
            })?;

            Ok(PlaylistPage {
                total,
                offset: q.offset.max(0),
                items: rows.filter_map(Result::ok).collect(),
            })
        })
    }

    pub fn list_groups(&self, playlist_id: Option<i64>) -> Result<Vec<(String, i64)>> {
        self.db.with_read(|conn| {
            let (sql, p): (&str, Vec<SqlValue>) = if let Some(pid) = playlist_id {
                (
                    "SELECT CASE WHEN group_title = '' THEN 'Uncategorized' ELSE group_title END AS g, COUNT(*)
                     FROM playlist_items WHERE playlist_id = ?1 GROUP BY g ORDER BY g COLLATE NOCASE ASC",
                    vec![SqlValue::Integer(pid)],
                )
            } else {
                (
                    "SELECT CASE WHEN group_title = '' THEN 'Uncategorized' ELSE group_title END AS g, COUNT(*)
                     FROM playlist_items GROUP BY g ORDER BY g COLLATE NOCASE ASC",
                    vec![],
                )
            };
            let mut stmt = conn.prepare(sql)?;
            let rows = stmt.query_map(rusqlite::params_from_iter(p.iter()), |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?))
            })?;
            Ok(rows.filter_map(Result::ok).collect())
        })
    }

    pub fn toggle_favorite(&self, item_id: i64) -> Result<bool> {
        self.db.with_write(|conn| {
            conn.execute(
                "UPDATE playlist_items SET is_favorite = CASE WHEN is_favorite = 0 THEN 1 ELSE 0 END WHERE id = ?1",
                params![item_id],
            )?;
            let fav: i64 = conn.query_row(
                "SELECT is_favorite FROM playlist_items WHERE id = ?1",
                params![item_id],
                |r| r.get(0),
            )?;
            Ok(fav != 0)
        })
    }

    pub fn mark_played(&self, item_id: i64) -> Result<()> {
        let now = Utc::now().timestamp();
        self.db.with_write(|conn| {
            conn.execute(
                "UPDATE playlist_items SET play_count = play_count + 1, last_played_at = ?1 WHERE id = ?2",
                params![now, item_id],
            )?;
            Ok(())
        })
    }

    pub fn reorder_item(&self, playlist_id: i64, from_pos: i64, to_pos: i64) -> Result<()> {
        if from_pos == to_pos {
            return Ok(());
        }
        self.db.with_write(|conn| {
            let tx = conn.transaction()?;
            let item_id: i64 = tx.query_row(
                "SELECT id FROM playlist_items WHERE playlist_id = ?1 AND position = ?2 LIMIT 1",
                params![playlist_id, from_pos],
                |r| r.get(0),
            )?;
            if from_pos < to_pos {
                tx.execute(
                    "UPDATE playlist_items SET position = position - 1 WHERE playlist_id = ?1 AND position > ?2 AND position <= ?3",
                    params![playlist_id, from_pos, to_pos],
                )?;
            } else {
                tx.execute(
                    "UPDATE playlist_items SET position = position + 1 WHERE playlist_id = ?1 AND position >= ?2 AND position < ?3",
                    params![playlist_id, to_pos, from_pos],
                )?;
            }
            tx.execute(
                "UPDATE playlist_items SET position = ?1 WHERE id = ?2",
                params![to_pos, item_id],
            )?;
            tx.commit()?;
            Ok(())
        })
    }

    pub fn export_playlist(&self, playlist_id: i64, dest: &Path, format: &str) -> Result<usize> {
        let entries: Vec<ParsedPlaylistEntry> = self.db.with_read(|conn| {
            let mut stmt = conn.prepare(
                "SELECT title, url, duration_sec, group_title, tvg_id, tvg_name, tvg_logo, user_agent, referrer
                 FROM playlist_items WHERE playlist_id = ?1 ORDER BY position ASC",
            )?;
            let rows = stmt.query_map(params![playlist_id], |r| {
                Ok(ParsedPlaylistEntry {
                    title: r.get(0)?,
                    url: r.get(1)?,
                    duration_sec: r.get(2)?,
                    group_title: r.get(3)?,
                    tvg_id: r.get(4)?,
                    tvg_name: r.get(5)?,
                    tvg_logo: r.get(6)?,
                    user_agent: r.get(7)?,
                    referrer: r.get(8)?,
                })
            })?;
            Ok(rows.filter_map(Result::ok).collect())
        })?;

        let content = match format.to_ascii_lowercase().as_str() {
            "pls" => format_pls(&entries),
            "xspf" => format_xspf(&entries),
            _ => format_m3u8(&entries),
        };
        std::fs::write(dest, content)?;
        Ok(entries.len())
    }
}
