pub mod xmltv;

use crate::database::Database;
use anyhow::Result;
use chrono::Utc;
use rusqlite::params;
use serde::{Deserialize, Serialize};
use std::io::BufReader;
use xmltv::{parse_xmltv_stream, EpgChannel, EpgProgramme};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NowNextGuide {
    pub channel_id: String,
    pub current: Option<EpgProgramme>,
    pub next: Option<EpgProgramme>,
}

#[derive(Clone)]
pub struct EpgStore {
    db: Database,
}

impl EpgStore {
    pub fn new(db: Database) -> Self {
        Self { db }
    }

    pub fn import_xmltv_bytes(&self, bytes: &[u8]) -> Result<(usize, usize)> {
        let mut channels: Vec<EpgChannel> = Vec::with_capacity(512);
        let mut programmes: Vec<EpgProgramme> = Vec::with_capacity(4096);

        let (cc, pc) = parse_xmltv_stream(
            BufReader::new(bytes),
            |c| channels.push(c),
            |p| programmes.push(p),
        )?;

        self.db.with_write(|conn| {
            let tx = conn.transaction()?;
            tx.execute("DELETE FROM epg_programmes", [])?;
            tx.execute("DELETE FROM epg_channels", [])?;
            {
                let mut sc = tx.prepare_cached(
                    "INSERT OR REPLACE INTO epg_channels(channel_id, display_name, icon_url) VALUES (?1, ?2, ?3)",
                )?;
                for c in &channels {
                    sc.execute(params![c.channel_id, c.display_name, c.icon_url])?;
                }
            }
            {
                let mut sp = tx.prepare_cached(
                    "INSERT INTO epg_programmes(channel_id, title, description, category, start_utc, end_utc)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
                )?;
                for p in &programmes {
                    sp.execute(params![
                        p.channel_id,
                        p.title,
                        p.description,
                        p.category,
                        p.start_utc,
                        p.end_utc
                    ])?;
                }
            }
            tx.commit()?;
            Ok(())
        })?;

        Ok((cc, pc))
    }

    pub fn now_and_next(&self, channel_id: &str) -> Result<NowNextGuide> {
        let now = Utc::now().timestamp();
        self.db.with_read(|conn| {
            let mut cur_stmt = conn.prepare(
                "SELECT channel_id, title, description, category, start_utc, end_utc
                 FROM epg_programmes
                 WHERE channel_id = ?1 AND start_utc <= ?2 AND end_utc > ?2
                 ORDER BY start_utc ASC LIMIT 1",
            )?;
            let current = cur_stmt
                .query_row(params![channel_id, now], |r| {
                    Ok(EpgProgramme {
                        channel_id: r.get(0)?,
                        title: r.get(1)?,
                        description: r.get(2)?,
                        category: r.get(3)?,
                        start_utc: r.get(4)?,
                        end_utc: r.get(5)?,
                    })
                })
                .ok();

            let mut next_stmt = conn.prepare(
                "SELECT channel_id, title, description, category, start_utc, end_utc
                 FROM epg_programmes
                 WHERE channel_id = ?1 AND start_utc > ?2
                 ORDER BY start_utc ASC LIMIT 1",
            )?;
            let next = next_stmt
                .query_row(params![channel_id, now], |r| {
                    Ok(EpgProgramme {
                        channel_id: r.get(0)?,
                        title: r.get(1)?,
                        description: r.get(2)?,
                        category: r.get(3)?,
                        start_utc: r.get(4)?,
                        end_utc: r.get(5)?,
                    })
                })
                .ok();

            Ok(NowNextGuide {
                channel_id: channel_id.to_string(),
                current,
                next,
            })
        })
    }

    pub fn channel_schedule(&self, channel_id: &str, limit: i64) -> Result<Vec<EpgProgramme>> {
        let now = Utc::now().timestamp() - 3600;
        self.db.with_read(|conn| {
            let mut stmt = conn.prepare(
                "SELECT channel_id, title, description, category, start_utc, end_utc
                 FROM epg_programmes
                 WHERE channel_id = ?1 AND end_utc >= ?2
                 ORDER BY start_utc ASC LIMIT ?3",
            )?;
            let rows = stmt.query_map(params![channel_id, now, limit], |r| {
                Ok(EpgProgramme {
                    channel_id: r.get(0)?,
                    title: r.get(1)?,
                    description: r.get(2)?,
                    category: r.get(3)?,
                    start_utc: r.get(4)?,
                    end_utc: r.get(5)?,
                })
            })?;
            Ok(rows.filter_map(Result::ok).collect())
        })
    }
}
