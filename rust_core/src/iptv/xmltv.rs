use chrono::{DateTime, FixedOffset, NaiveDateTime, TimeZone, Utc};
use quick_xml::events::Event;
use quick_xml::Reader;
use serde::{Deserialize, Serialize};
use std::io::BufRead;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EpgChannel {
    pub channel_id: String,
    pub display_name: String,
    pub icon_url: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EpgProgramme {
    pub channel_id: String,
    pub title: String,
    pub description: String,
    pub category: String,
    pub start_utc: i64,
    pub end_utc: i64,
}

/// Parses XMLTV timestamps like `20261212223000 +0530` or `20261212223000` safely.
/// Returns None on invalid/unparseable dates without panicking.
pub fn parse_xmltv_timestamp(raw: &str) -> Option<i64> {
    let trimmed = raw.trim();
    if trimmed.len() < 14 {
        return None;
    }
    let digits: String = trimmed.chars().take(14).collect();
    let naive = NaiveDateTime::parse_from_str(&digits, "%Y%m%d%H%M%S").ok()?;
    let tz_part = trimmed[14..].trim();
    if tz_part.len() >= 5 && (tz_part.starts_with('+') || tz_part.starts_with('-')) {
        let sign = if tz_part.starts_with('-') { -1 } else { 1 };
        let hh: i32 = tz_part[1..3].parse().ok()?;
        let mm: i32 = tz_part[3..5].parse().ok()?;
        let offset = FixedOffset::east_opt(sign * (hh * 3600 + mm * 60))?;
        let dt: DateTime<FixedOffset> = offset.from_local_datetime(&naive).single()?;
        return Some(dt.timestamp());
    }
    Some(Utc.from_utc_datetime(&naive).timestamp())
}

pub fn parse_xmltv_stream<R: BufRead, FC, FP>(
    reader: R,
    mut on_channel: FC,
    mut on_programme: FP,
) -> anyhow::Result<(usize, usize)>
where
    FC: FnMut(EpgChannel),
    FP: FnMut(EpgProgramme),
{
    let mut xml = Reader::from_reader(reader);
    xml.config_mut().trim_text(true);
    let mut buf = Vec::with_capacity(8192);

    enum Cur {
        None,
        Channel(EpgChannel),
        Programme(EpgProgramme),
    }

    let mut cur = Cur::None;
    let mut tag = String::new();
    let mut ch_count = 0usize;
    let mut prog_count = 0usize;

    loop {
        match xml.read_event_into(&mut buf) {
            Ok(Event::Start(e)) => {
                let name = String::from_utf8_lossy(e.local_name().as_ref()).to_string();
                match name.as_str() {
                    "channel" => {
                        let mut id = String::new();
                        for attr in e.attributes().flatten() {
                            if attr.key.as_ref() == b"id" {
                                id = String::from_utf8_lossy(&attr.value).into_owned();
                            }
                        }
                        cur = Cur::Channel(EpgChannel {
                            channel_id: id,
                            display_name: String::new(),
                            icon_url: String::new(),
                        });
                    }
                    "programme" => {
                        let mut ch = String::new();
                        let mut start = 0i64;
                        let mut stop = 0i64;
                        for attr in e.attributes().flatten() {
                            let val = String::from_utf8_lossy(&attr.value);
                            match attr.key.as_ref() {
                                b"channel" => ch = val.into_owned(),
                                b"start" => start = parse_xmltv_timestamp(&val).unwrap_or(0),
                                b"stop" => stop = parse_xmltv_timestamp(&val).unwrap_or(0),
                                _ => {}
                            }
                        }
                        if stop <= start && start > 0 {
                            stop = start + 1800; // fallback 30m window when stop missing/invalid
                        }
                        cur = Cur::Programme(EpgProgramme {
                            channel_id: ch,
                            title: String::new(),
                            description: String::new(),
                            category: String::new(),
                            start_utc: start,
                            end_utc: stop,
                        });
                    }
                    "icon" => {
                        if let Cur::Channel(ref mut c) = cur {
                            for attr in e.attributes().flatten() {
                                if attr.key.as_ref() == b"src" {
                                    c.icon_url = String::from_utf8_lossy(&attr.value).into_owned();
                                }
                            }
                        }
                    }
                    _ => tag = name,
                }
            }
            Ok(Event::Empty(e)) => {
                let name = String::from_utf8_lossy(e.local_name().as_ref()).to_string();
                if name == "icon" {
                    if let Cur::Channel(ref mut c) = cur {
                        for attr in e.attributes().flatten() {
                            if attr.key.as_ref() == b"src" {
                                c.icon_url = String::from_utf8_lossy(&attr.value).into_owned();
                            }
                        }
                    }
                }
            }
            Ok(Event::Text(e)) => {
                let text = e.unescape().map(|s| s.into_owned()).unwrap_or_default();
                match (&mut cur, tag.as_str()) {
                    (Cur::Channel(c), "display-name") => {
                        if c.display_name.is_empty() {
                            c.display_name = text;
                        }
                    }
                    (Cur::Programme(p), "title") => {
                        if p.title.is_empty() {
                            p.title = text;
                        }
                    }
                    (Cur::Programme(p), "desc") => {
                        if p.description.is_empty() {
                            p.description = text;
                        }
                    }
                    (Cur::Programme(p), "category") => {
                        if p.category.is_empty() {
                            p.category = text;
                        }
                    }
                    _ => {}
                }
            }
            Ok(Event::End(e)) => {
                let name = String::from_utf8_lossy(e.local_name().as_ref()).to_string();
                if name == "channel" {
                    if let Cur::Channel(c) = std::mem::replace(&mut cur, Cur::None) {
                        if !c.channel_id.is_empty() {
                            ch_count += 1;
                            on_channel(c);
                        }
                    }
                } else if name == "programme" {
                    if let Cur::Programme(p) = std::mem::replace(&mut cur, Cur::None) {
                        if !p.channel_id.is_empty() && p.start_utc > 0 && !p.title.is_empty() {
                            prog_count += 1;
                            on_programme(p);
                        }
                    }
                }
                tag.clear();
            }
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
        buf.clear();
    }

    Ok((ch_count, prog_count))
}
