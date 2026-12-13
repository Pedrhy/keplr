use anyhow::{Context, Result};
use rusqlite::{Connection, OpenFlags};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

/// Thread-safe SQLite3 WAL + FTS5 database handle.
/// Writes are serialized through `write_conn`; concurrent virtualized UI reads
/// open short-lived WAL read-only connections (microseconds with mmap & 32MB cache)
/// or reuse a dedicated read connection without blocking behind background imports.
#[derive(Clone)]
pub struct Database {
    path: Arc<PathBuf>,
    write_conn: Arc<Mutex<Connection>>,
}

impl Database {
    pub fn open(path: &Path) -> Result<Self> {
        let conn = Self::configure_conn(Connection::open(path).with_context(|| {
            format!("Failed to open SQLite database at {}", path.display())
        })?, false)?;

        Self::migrate(&conn)?;

        Ok(Self {
            path: Arc::new(path.to_path_buf()),
            write_conn: Arc::new(Mutex::new(conn)),
        })
    }

    pub fn in_memory_for_test() -> Result<Self> {
        let conn = Self::configure_conn(Connection::open_in_memory()?, false)?;
        Self::migrate(&conn)?;
        Ok(Self {
            path: Arc::new(PathBuf::from(":memory:")),
            write_conn: Arc::new(Mutex::new(conn)),
        })
    }

    fn configure_conn(conn: Connection, read_only: bool) -> Result<Connection> {
        conn.busy_timeout(std::time::Duration::from_millis(5000))?;
        conn.execute_batch(
            "PRAGMA foreign_keys = ON;
             PRAGMA temp_store = MEMORY;
             PRAGMA cache_size = -32768;",
        )?;
        if !read_only {
            conn.execute_batch(
                "PRAGMA journal_mode = WAL;
                 PRAGMA synchronous = NORMAL;",
            )?;
        }
        Ok(conn)
    }

    pub fn with_write<F, T>(&self, f: F) -> Result<T>
    where
        F: FnOnce(&mut Connection) -> Result<T>,
    {
        let mut guard = self
            .write_conn
            .lock()
            .map_err(|_| anyhow::anyhow!("Database write mutex poisoned"))?;
        f(&mut guard)
    }

    pub fn with_read<F, T>(&self, f: F) -> Result<T>
    where
        F: FnOnce(&Connection) -> Result<T>,
    {
        if self.path.as_os_str() == ":memory:" {
            let guard = self
                .write_conn
                .lock()
                .map_err(|_| anyhow::anyhow!("Database mutex poisoned"))?;
            return f(&guard);
        }
        let ro = Self::configure_conn(
            Connection::open_with_flags(
                self.path.as_ref(),
                OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
            )?,
            true,
        )?;
        f(&ro)
    }

    fn migrate(conn: &Connection) -> Result<()> {
        conn.execute_batch(
            r#"
            CREATE TABLE IF NOT EXISTS schema_version (
                version INTEGER PRIMARY KEY
            );

            CREATE TABLE IF NOT EXISTS playlists (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL,
                folder TEXT NOT NULL DEFAULT '',
                source_url TEXT NOT NULL DEFAULT '',
                kind TEXT NOT NULL DEFAULT 'local',
                item_count INTEGER NOT NULL DEFAULT 0,
                created_at INTEGER NOT NULL DEFAULT 0,
                updated_at INTEGER NOT NULL DEFAULT 0
            );

            CREATE TABLE IF NOT EXISTS playlist_items (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                playlist_id INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
                position INTEGER NOT NULL,
                title TEXT NOT NULL,
                url TEXT NOT NULL,
                duration_sec REAL NOT NULL DEFAULT -1,
                group_title TEXT NOT NULL DEFAULT '',
                tvg_id TEXT NOT NULL DEFAULT '',
                tvg_name TEXT NOT NULL DEFAULT '',
                tvg_logo TEXT NOT NULL DEFAULT '',
                user_agent TEXT NOT NULL DEFAULT '',
                referrer TEXT NOT NULL DEFAULT '',
                is_favorite INTEGER NOT NULL DEFAULT 0,
                play_count INTEGER NOT NULL DEFAULT 0,
                last_played_at INTEGER NOT NULL DEFAULT 0
            );

            CREATE INDEX IF NOT EXISTS idx_pl_items_pos ON playlist_items(playlist_id, position);
            CREATE INDEX IF NOT EXISTS idx_pl_items_group ON playlist_items(playlist_id, group_title);
            CREATE INDEX IF NOT EXISTS idx_pl_items_fav ON playlist_items(is_favorite) WHERE is_favorite = 1;
            CREATE INDEX IF NOT EXISTS idx_pl_items_recent ON playlist_items(last_played_at DESC) WHERE last_played_at > 0;

            CREATE VIRTUAL TABLE IF NOT EXISTS playlist_items_fts USING fts5(
                title,
                group_title,
                url,
                content='playlist_items',
                content_rowid='id'
            );

            CREATE TRIGGER IF NOT EXISTS trg_pl_items_ai AFTER INSERT ON playlist_items BEGIN
                INSERT INTO playlist_items_fts(rowid, title, group_title, url)
                VALUES (new.id, new.title, new.group_title, new.url);
            END;
            CREATE TRIGGER IF NOT EXISTS trg_pl_items_ad AFTER DELETE ON playlist_items BEGIN
                INSERT INTO playlist_items_fts(playlist_items_fts, rowid, title, group_title, url)
                VALUES ('delete', old.id, old.title, old.group_title, old.url);
            END;
            CREATE TRIGGER IF NOT EXISTS trg_pl_items_au AFTER UPDATE OF title, group_title, url ON playlist_items BEGIN
                INSERT INTO playlist_items_fts(playlist_items_fts, rowid, title, group_title, url)
                VALUES ('delete', old.id, old.title, old.group_title, old.url);
                INSERT INTO playlist_items_fts(rowid, title, group_title, url)
                VALUES (new.id, new.title, new.group_title, new.url);
            END;

            CREATE TABLE IF NOT EXISTS playback_history (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                media_path TEXT UNIQUE NOT NULL,
                title TEXT NOT NULL DEFAULT '',
                position_sec REAL NOT NULL DEFAULT 0,
                duration_sec REAL NOT NULL DEFAULT 0,
                last_played_at INTEGER NOT NULL DEFAULT 0,
                play_count INTEGER NOT NULL DEFAULT 1
            );
            CREATE INDEX IF NOT EXISTS idx_history_recent ON playback_history(last_played_at DESC);

            CREATE TABLE IF NOT EXISTS epg_channels (
                channel_id TEXT PRIMARY KEY,
                display_name TEXT NOT NULL DEFAULT '',
                icon_url TEXT NOT NULL DEFAULT ''
            );

            CREATE TABLE IF NOT EXISTS epg_programmes (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                channel_id TEXT NOT NULL,
                title TEXT NOT NULL,
                description TEXT NOT NULL DEFAULT '',
                category TEXT NOT NULL DEFAULT '',
                start_utc INTEGER NOT NULL,
                end_utc INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_epg_lookup ON epg_programmes(channel_id, start_utc, end_utc);

            CREATE TABLE IF NOT EXISTS saved_streams (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL,
                url TEXT UNIQUE NOT NULL,
                user_agent TEXT NOT NULL DEFAULT '',
                headers_json TEXT NOT NULL DEFAULT '{}',
                created_at INTEGER NOT NULL DEFAULT 0
            );

            CREATE TABLE IF NOT EXISTS media_folders (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                path TEXT UNIQUE NOT NULL,
                added_at INTEGER NOT NULL DEFAULT 0
            );

            CREATE TABLE IF NOT EXISTS media_items (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                path TEXT UNIQUE NOT NULL,
                folder_id INTEGER REFERENCES media_folders(id) ON DELETE CASCADE,
                title TEXT NOT NULL,
                media_type TEXT NOT NULL DEFAULT 'video',
                duration_sec REAL NOT NULL DEFAULT 0,
                width INTEGER NOT NULL DEFAULT 0,
                height INTEGER NOT NULL DEFAULT 0,
                video_codec TEXT NOT NULL DEFAULT '',
                audio_codec TEXT NOT NULL DEFAULT '',
                file_size INTEGER NOT NULL DEFAULT 0,
                mtime INTEGER NOT NULL DEFAULT 0,
                thumbnail_path TEXT NOT NULL DEFAULT '',
                resume_sec REAL NOT NULL DEFAULT 0,
                is_favorite INTEGER NOT NULL DEFAULT 0,
                play_count INTEGER NOT NULL DEFAULT 0,
                last_played_at INTEGER NOT NULL DEFAULT 0,
                added_at INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS idx_media_folder ON media_items(folder_id);
            CREATE INDEX IF NOT EXISTS idx_media_recent ON media_items(last_played_at DESC);

            CREATE VIRTUAL TABLE IF NOT EXISTS media_items_fts USING fts5(
                title,
                path,
                content='media_items',
                content_rowid='id'
            );
            CREATE TRIGGER IF NOT EXISTS trg_media_ai AFTER INSERT ON media_items BEGIN
                INSERT INTO media_items_fts(rowid, title, path) VALUES (new.id, new.title, new.path);
            END;
            CREATE TRIGGER IF NOT EXISTS trg_media_ad AFTER DELETE ON media_items BEGIN
                INSERT INTO media_items_fts(media_items_fts, rowid, title, path) VALUES ('delete', old.id, old.title, old.path);
            END;
            CREATE TRIGGER IF NOT EXISTS trg_media_au AFTER UPDATE OF title, path ON media_items BEGIN
                INSERT INTO media_items_fts(media_items_fts, rowid, title, path) VALUES ('delete', old.id, old.title, old.path);
                INSERT INTO media_items_fts(rowid, title, path) VALUES (new.id, new.title, new.path);
            END;

            CREATE TABLE IF NOT EXISTS collections (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT UNIQUE NOT NULL,
                created_at INTEGER NOT NULL DEFAULT 0
            );

            CREATE TABLE IF NOT EXISTS collection_items (
                collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
                media_id INTEGER NOT NULL REFERENCES media_items(id) ON DELETE CASCADE,
                PRIMARY KEY (collection_id, media_id)
            );

            CREATE TABLE IF NOT EXISTS plugin_states (
                plugin_id TEXT PRIMARY KEY,
                enabled INTEGER NOT NULL DEFAULT 0,
                granted_permissions TEXT NOT NULL DEFAULT '[]',
                config_json TEXT NOT NULL DEFAULT '{}'
            );

            INSERT OR IGNORE INTO schema_version(version) VALUES (1);
            "#,
        )?;
        Ok(())
    }
}
