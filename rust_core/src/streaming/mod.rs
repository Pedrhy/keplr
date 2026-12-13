use crate::database::Database;
use anyhow::Result;
use chrono::Utc;
use rusqlite::params;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SavedStream {
    pub id: i64,
    pub name: String,
    pub url: String,
    pub user_agent: String,
    pub headers_json: String,
    pub created_at: i64,
}

#[derive(Clone)]
pub struct StreamStore {
    db: Database,
}

impl StreamStore {
    pub fn new(db: Database) -> Self {
        Self { db }
    }

    pub fn list(&self) -> Result<Vec<SavedStream>> {
        self.db.with_read(|conn| {
            let mut stmt = conn.prepare(
                "SELECT id, name, url, user_agent, headers_json, created_at
                 FROM saved_streams ORDER BY created_at DESC",
            )?;
            let rows = stmt.query_map([], |r| {
                Ok(SavedStream {
                    id: r.get(0)?,
                    name: r.get(1)?,
                    url: r.get(2)?,
                    user_agent: r.get(3)?,
                    headers_json: r.get(4)?,
                    created_at: r.get(5)?,
                })
            })?;
            Ok(rows.filter_map(Result::ok).collect())
        })
    }

    pub fn save_stream(&self, name: &str, url: &str, user_agent: &str) -> Result<i64> {
        let now = Utc::now().timestamp();
        self.db.with_write(|conn| {
            conn.execute(
                "INSERT INTO saved_streams(name, url, user_agent, headers_json, created_at)
                 VALUES (?1, ?2, ?3, '{}', ?4)
                 ON CONFLICT(url) DO UPDATE SET name = excluded.name, user_agent = excluded.user_agent",
                params![name, url, user_agent, now],
            )?;
            Ok(conn.last_insert_rowid())
        })
    }

    pub fn delete_stream(&self, id: i64) -> Result<()> {
        self.db.with_write(|conn| {
            conn.execute("DELETE FROM saved_streams WHERE id = ?1", params![id])?;
            Ok(())
        })
    }
}
