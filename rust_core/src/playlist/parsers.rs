use quick_xml::events::Event;
use quick_xml::Reader;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::io::{BufRead, BufReader, Read};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ParsedPlaylistEntry {
    pub title: String,
    pub url: String,
    pub duration_sec: f64,
    pub group_title: String,
    pub tvg_id: String,
    pub tvg_name: String,
    pub tvg_logo: String,
    pub user_agent: String,
    pub referrer: String,
}

impl Default for ParsedPlaylistEntry {
    fn default() -> Self {
        Self {
            title: String::new(),
            url: String::new(),
            duration_sec: -1.0,
            group_title: String::new(),
            tvg_id: String::new(),
            tvg_name: String::new(),
            tvg_logo: String::new(),
            user_agent: String::new(),
            referrer: String::new(),
        }
    }
}

fn parse_extinf_attributes(attr_str: &str) -> HashMap<String, String> {
    let mut map = HashMap::new();
    let bytes = attr_str.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        while i < bytes.len() && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        let key_start = i;
        while i < bytes.len() && bytes[i] != b'=' && !bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        if i >= bytes.len() || bytes[i] != b'=' {
            while i < bytes.len() && !bytes[i].is_ascii_whitespace() {
                i += 1;
            }
            continue;
        }
        let key = attr_str[key_start..i].to_lowercase();
        i += 1; // skip '='
        if i < bytes.len() && (bytes[i] == b'"' || bytes[i] == b'\'') {
            let quote = bytes[i];
            i += 1;
            let val_start = i;
            while i < bytes.len() && bytes[i] != quote {
                i += 1;
            }
            map.insert(key, attr_str[val_start..i].to_string());
            if i < bytes.len() {
                i += 1;
            }
        } else {
            let val_start = i;
            while i < bytes.len() && !bytes[i].is_ascii_whitespace() {
                i += 1;
            }
            map.insert(key, attr_str[val_start..i].to_string());
        }
    }
    map
}

fn split_extinf_meta_and_title(rest: &str) -> (&str, &str) {
    let mut in_quotes = false;
    let mut quote_char = '"';
    for (idx, ch) in rest.char_indices() {
        if in_quotes {
            if ch == quote_char {
                in_quotes = false;
            }
        } else if ch == '"' || ch == '\'' {
            in_quotes = true;
            quote_char = ch;
        } else if ch == ',' {
            return (&rest[..idx], rest[idx + 1..].trim());
        }
    }
    (rest, "")
}

/// Streaming M3U / M3U8 parser invoking `on_entry` per entry; returns `false` from callback to cancel.
pub fn parse_m3u_stream<R: Read, F>(reader: R, mut on_entry: F) -> anyhow::Result<usize>
where
    F: FnMut(ParsedPlaylistEntry) -> bool,
{
    let mut buf = BufReader::with_capacity(64 * 1024, reader);
    let mut line = String::with_capacity(512);
    let mut current = ParsedPlaylistEntry::default();
    let mut has_pending_meta = false;
    let mut count = 0usize;

    loop {
        line.clear();
        let n = buf.read_line(&mut line)?;
        if n == 0 {
            break;
        }
        let trimmed = line.trim().trim_start_matches('\u{feff}');
        if trimmed.is_empty() {
            continue;
        }
        if trimmed.starts_with("#EXTM3U") {
            continue;
        }
        if let Some(rest) = trimmed.strip_prefix("#EXTINF:") {
            let (meta_part, title_part) = split_extinf_meta_and_title(rest);
            let mut parts = meta_part.splitn(2, char::is_whitespace);
            let dur_str = parts.next().unwrap_or("-1").trim();
            current.duration_sec = dur_str.parse::<f64>().unwrap_or(-1.0);
            if let Some(attr_str) = parts.next() {
                let attrs = parse_extinf_attributes(attr_str);
                if let Some(v) = attrs.get("tvg-id") { current.tvg_id = v.clone(); }
                if let Some(v) = attrs.get("tvg-name") { current.tvg_name = v.clone(); }
                if let Some(v) = attrs.get("tvg-logo") { current.tvg_logo = v.clone(); }
                if let Some(v) = attrs.get("group-title") { current.group_title = v.clone(); }
            }
            current.title = if !title_part.is_empty() {
                title_part.to_string()
            } else if !current.tvg_name.is_empty() {
                current.tvg_name.clone()
            } else {
                String::new()
            };
            has_pending_meta = true;
            continue;
        }
        if let Some(grp) = trimmed.strip_prefix("#EXTGRP:") {
            current.group_title = grp.trim().to_string();
            has_pending_meta = true;
            continue;
        }
        if let Some(opt) = trimmed.strip_prefix("#EXTVLCOPT:") {
            if let Some(ua) = opt.strip_prefix("http-user-agent=") {
                current.user_agent = ua.trim().to_string();
            } else if let Some(rf) = opt.strip_prefix("http-referrer=") {
                current.referrer = rf.trim().to_string();
            }
            continue;
        }
        if trimmed.starts_with('#') {
            continue;
        }

        // Actual media URL / path line
        let mut entry = if has_pending_meta {
            std::mem::take(&mut current)
        } else {
            ParsedPlaylistEntry::default()
        };
        has_pending_meta = false;
        entry.url = trimmed.to_string();
        if entry.title.is_empty() {
            entry.title = entry
                .url
                .rsplit(['/', '\\'])
                .next()
                .filter(|s| !s.is_empty())
                .unwrap_or(&entry.url)
                .to_string();
        }
        count += 1;
        if !on_entry(entry) {
            break;
        }
    }
    Ok(count)
}

pub fn parse_pls_stream<R: Read, F>(reader: R, mut on_entry: F) -> anyhow::Result<usize>
where
    F: FnMut(ParsedPlaylistEntry) -> bool,
{
    let buf = BufReader::new(reader);
    let mut files: HashMap<usize, String> = HashMap::new();
    let mut titles: HashMap<usize, String> = HashMap::new();
    let mut lengths: HashMap<usize, f64> = HashMap::new();

    for line_res in buf.lines() {
        let line = line_res?;
        let t = line.trim();
        if t.is_empty() || t.starts_with('[') || t.starts_with('#') || t.starts_with(';') {
            continue;
        }
        if let Some((k, v)) = t.split_once('=') {
            let kl = k.trim().to_ascii_lowercase();
            let val = v.trim().to_string();
            if let Some(num) = kl.strip_prefix("file").and_then(|s| s.parse::<usize>().ok()) {
                files.insert(num, val);
            } else if let Some(num) = kl.strip_prefix("title").and_then(|s| s.parse::<usize>().ok()) {
                titles.insert(num, val);
            } else if let Some(num) = kl.strip_prefix("length").and_then(|s| s.parse::<usize>().ok()) {
                lengths.insert(num, val.parse::<f64>().unwrap_or(-1.0));
            }
        }
    }

    let mut keys: Vec<usize> = files.keys().copied().collect();
    keys.sort_unstable();
    let mut count = 0usize;
    for idx in keys {
        if let Some(url) = files.remove(&idx) {
            let title = titles
                .remove(&idx)
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| {
                    url.rsplit(['/', '\\']).next().unwrap_or(&url).to_string()
                });
            let duration_sec = lengths.remove(&idx).unwrap_or(-1.0);
            count += 1;
            if !on_entry(ParsedPlaylistEntry {
                title,
                url,
                duration_sec,
                ..Default::default()
            }) {
                break;
            }
        }
    }
    Ok(count)
}

pub fn parse_xspf_stream<R: BufRead, F>(reader: R, mut on_entry: F) -> anyhow::Result<usize>
where
    F: FnMut(ParsedPlaylistEntry) -> bool,
{
    let mut xml = Reader::from_reader(reader);
    xml.config_mut().trim_text(true);
    let mut buf = Vec::with_capacity(4096);
    let mut in_track = false;
    let mut current_tag = String::new();
    let mut current = ParsedPlaylistEntry::default();
    let mut count = 0usize;

    loop {
        match xml.read_event_into(&mut buf) {
            Ok(Event::Start(e)) => {
                let name = String::from_utf8_lossy(e.local_name().as_ref()).to_string();
                if name == "track" {
                    in_track = true;
                    current = ParsedPlaylistEntry::default();
                } else if in_track {
                    current_tag = name;
                }
            }
            Ok(Event::Text(e)) if in_track => {
                let text = e.unescape().map(|s| s.into_owned()).unwrap_or_default();
                match current_tag.as_str() {
                    "location" => current.url = text,
                    "title" => current.title = text,
                    "album" => current.group_title = text,
                    "duration" => {
                        if let Ok(ms) = text.parse::<f64>() {
                            current.duration_sec = ms / 1000.0;
                        }
                    }
                    _ => {}
                }
            }
            Ok(Event::End(e)) => {
                let name = String::from_utf8_lossy(e.local_name().as_ref()).to_string();
                if name == "track" && in_track {
                    in_track = false;
                    if !current.url.is_empty() {
                        if current.title.is_empty() {
                            current.title = current.url.rsplit(['/', '\\']).next().unwrap_or(&current.url).to_string();
                        }
                        count += 1;
                        if !on_entry(std::mem::take(&mut current)) {
                            break;
                        }
                    }
                }
                current_tag.clear();
            }
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
        buf.clear();
    }
    Ok(count)
}

pub fn format_m3u8(entries: &[ParsedPlaylistEntry]) -> String {
    let mut out = String::from("#EXTM3U\n");
    for e in entries {
        let dur = e.duration_sec.round() as i64;
        out.push_str(&format!(
            "#EXTINF:{dur} tvg-id=\"{}\" tvg-name=\"{}\" tvg-logo=\"{}\" group-title=\"{}\",{}\n",
            e.tvg_id.replace('"', "'"),
            e.tvg_name.replace('"', "'"),
            e.tvg_logo.replace('"', "'"),
            e.group_title.replace('"', "'"),
            e.title
        ));
        if !e.user_agent.is_empty() {
            out.push_str(&format!("#EXTVLCOPT:http-user-agent={}\n", e.user_agent));
        }
        out.push_str(&e.url);
        out.push('\n');
    }
    out
}

pub fn format_pls(entries: &[ParsedPlaylistEntry]) -> String {
    let mut out = String::from("[playlist]\n");
    for (idx, e) in entries.iter().enumerate() {
        let n = idx + 1;
        out.push_str(&format!("File{n}={}\n", e.url));
        out.push_str(&format!("Title{n}={}\n", e.title));
        out.push_str(&format!("Length{n}={}\n", e.duration_sec.round() as i64));
    }
    out.push_str(&format!("NumberOfEntries={}\nVersion=2\n", entries.len()));
    out
}

pub fn format_xspf(entries: &[ParsedPlaylistEntry]) -> String {
    let esc = |s: &str| -> String {
        s.replace('&', "&amp;")
            .replace('<', "&lt;")
            .replace('>', "&gt;")
            .replace('"', "&quot;")
    };
    let mut out = String::from("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<playlist version=\"1\" xmlns=\"http://xspf.org/ns/0/\">\n  <trackList>\n");
    for e in entries {
        out.push_str("    <track>\n");
        out.push_str(&format!("      <location>{}</location>\n", esc(&e.url)));
        out.push_str(&format!("      <title>{}</title>\n", esc(&e.title)));
        if !e.group_title.is_empty() {
            out.push_str(&format!("      <album>{}</album>\n", esc(&e.group_title)));
        }
        if e.duration_sec > 0.0 {
            out.push_str(&format!("      <duration>{}</duration>\n", (e.duration_sec * 1000.0).round() as i64));
        }
        out.push_str("    </track>\n");
    }
    out.push_str("  </trackList>\n</playlist>\n");
    out
}
