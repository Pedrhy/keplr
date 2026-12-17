use crate::app::paths::AppPaths;
use crate::utils::ffmpeg::resolve_binary;
use sha2::{Digest, Sha256};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

#[cfg(windows)]
use std::os::windows::process::CommandExt;

#[cfg(windows)]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

const MAX_CUES_PER_TIMING: usize = 16;

#[derive(Debug, Clone)]
pub struct SanitizeReport {
    pub output: String,
    pub total_cues: usize,
    pub kept_cues: usize,
    pub dropped_drawing_cues: usize,
    pub deduped_cues: usize,
    pub capped_cues: usize,
    pub should_replace: bool,
}

/// Strips `{...}` ASS override tags and `<...>` HTML/SRT tags from a subtitle body.
pub fn strip_subtitle_tags(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let mut in_brace = false;
    let mut in_angle = false;
    for ch in input.chars() {
        if in_brace {
            if ch == '}' {
                in_brace = false;
            }
            continue;
        }
        if in_angle {
            if ch == '>' {
                in_angle = false;
            }
            continue;
        }
        match ch {
            '{' => in_brace = true,
            '<' => in_angle = true,
            _ => out.push(ch),
        }
    }
    out
}

fn parse_number_token(tok: &str) -> bool {
    let s = tok.trim();
    if s.is_empty() {
        return false;
    }
    let bytes = s.as_bytes();
    let start = if bytes[0] == b'-' || bytes[0] == b'+' { 1 } else { 0 };
    if start >= bytes.len() {
        return false;
    }
    let mut seen_digit = false;
    let mut seen_dot = false;
    for &b in &bytes[start..] {
        if b.is_ascii_digit() {
            seen_digit = true;
        } else if b == b'.' && !seen_dot {
            seen_dot = true;
        } else {
            return false;
        }
    }
    seen_digit
}

fn has_ass_draw_prefix(s: &str) -> bool {
    let mut it = s.split_whitespace();
    let (Some(cmd), Some(x), Some(y), Some(op)) = (it.next(), it.next(), it.next(), it.next()) else {
        return false;
    };
    cmd == "m"
        && parse_number_token(x)
        && parse_number_token(y)
        && matches!(op, "b" | "l" | "n" | "s" | "p" | "c" | "m")
}

fn contains_ass_draw_sequence(s: &str) -> bool {
    let tokens: Vec<&str> = s.split_whitespace().collect();
    if tokens.len() < 4 {
        return false;
    }
    for w in tokens.windows(4) {
        if w[0] == "m"
            && parse_number_token(w[1])
            && parse_number_token(w[2])
            && matches!(w[3], "b" | "l" | "n" | "s" | "p")
        {
            return true;
        }
    }
    false
}

/// Returns true if a subtitle cue consists of raw ASS vector drawing coordinates or box-font filler
/// that freezes libass HarfBuzz shaping when rendered as plain text.
pub fn looks_like_ass_drawing_or_filler(plain: &str, raw_body: &str) -> bool {
    let trimmed = plain.trim();
    if trimmed.is_empty() {
        return false;
    }
    if has_ass_draw_prefix(trimmed) {
        return true;
    }
    if (trimmed.len() > 500 || raw_body.contains("\\p0")) && contains_ass_draw_sequence(trimmed) {
        return true;
    }
    if raw_body.contains("BSOD")
        && trimmed.len() >= 4
        && trimmed.bytes().all(|b| matches!(b, b'b' | b'B' | b' ' | b'\t' | b'\r' | b'\n'))
    {
        return true;
    }
    false
}

/// Sanitizes an SRT subtitle payload by removing corrupted ASS drawing cues, BSOD filler spam,
/// identical `(timing, text)` color/shadow duplicates, and per-timestamp cue floods (>16).
pub fn sanitize_srt_text(raw: &str) -> SanitizeReport {
    let normalized = raw.trim_start_matches('\u{feff}').replace("\r\n", "\n");
    let mut kept_blocks: Vec<String> = Vec::new();
    let mut seen_pairs: HashSet<(String, String)> = HashSet::new();
    let mut timing_counts: HashMap<String, usize> = HashMap::new();

    let mut total_cues = 0usize;
    let mut dropped_drawing_cues = 0usize;
    let mut deduped_cues = 0usize;
    let mut capped_cues = 0usize;

    for block in normalized.split("\n\n") {
        let trimmed = block.trim();
        if trimmed.is_empty() {
            continue;
        }
        let mut lines = trimmed.lines();
        let Some(first) = lines.next() else { continue };
        let Some(second) = lines.next() else { continue };

        let (timing_line, body_lines): (&str, Vec<&str>) = if second.contains("-->") {
            (second.trim(), lines.collect())
        } else if first.contains("-->") {
            let mut rest = vec![second];
            rest.extend(lines);
            (first.trim(), rest)
        } else {
            continue;
        };

        if body_lines.is_empty() {
            continue;
        }
        total_cues += 1;

        let body = body_lines.join("\n");
        let plain = strip_subtitle_tags(&body);
        let plain_norm = plain.split_whitespace().collect::<Vec<_>>().join(" ");
        if plain_norm.is_empty() {
            continue;
        }

        if looks_like_ass_drawing_or_filler(&plain, &body) {
            dropped_drawing_cues += 1;
            continue;
        }

        let key = (timing_line.to_string(), plain_norm);
        if !seen_pairs.insert(key) {
            deduped_cues += 1;
            continue;
        }

        let cnt = timing_counts.entry(timing_line.to_string()).or_insert(0);
        if *cnt >= MAX_CUES_PER_TIMING {
            capped_cues += 1;
            continue;
        }
        *cnt += 1;

        let idx = kept_blocks.len() + 1;
        kept_blocks.push(format!("{idx}\n{timing_line}\n{body}"));
    }

    let kept_cues = kept_blocks.len();
    let should_replace = dropped_drawing_cues > 0 || deduped_cues > 50 || capped_cues > 0;
    let output = if kept_blocks.is_empty() {
        String::new()
    } else {
        format!("{}\n", kept_blocks.join("\n\n"))
    };

    SanitizeReport {
        output,
        total_cues,
        kept_cues,
        dropped_drawing_cues,
        deduped_cues,
        capped_cues,
        should_replace,
    }
}

/// Sanitizes an ASS/SSA subtitle payload if it contains oversized `\p1`/`\p2` vector drawing blocks
/// (when `strip_ass_drawings` is true) or unescaped coordinate/spam floods.
pub fn sanitize_ass_text(raw: &str, strip_ass_drawings: bool) -> SanitizeReport {
    let normalized = raw.trim_start_matches('\u{feff}').replace("\r\n", "\n");
    let mut out_lines: Vec<String> = Vec::new();
    let mut seen_pairs: HashSet<(String, String)> = HashSet::new();
    let mut timing_counts: HashMap<String, usize> = HashMap::new();

    let mut total_cues = 0usize;
    let mut kept_cues = 0usize;
    let mut dropped_drawing_cues = 0usize;
    let mut deduped_cues = 0usize;
    let mut capped_cues = 0usize;

    for line in normalized.lines() {
        if !line.starts_with("Dialogue:") {
            out_lines.push(line.to_string());
            continue;
        }
        total_cues += 1;
        // ASS Dialogue has 9 commas before Text
        let mut comma_pos = None;
        let mut commas = 0usize;
        for (i, ch) in line.char_indices() {
            if ch == ',' {
                commas += 1;
                if commas == 9 {
                    comma_pos = Some(i);
                    break;
                }
            }
        }
        let Some(pos) = comma_pos else {
            out_lines.push(line.to_string());
            kept_cues += 1;
            continue;
        };
        let header = &line[..pos + 1];
        let text = &line[pos + 1..];

        // Extract Start,End timing (fields 1 and 2 after "Dialogue: Layer,")
        let mut fields = header.split(',');
        let _layer = fields.next();
        let start = fields.next().unwrap_or("");
        let end = fields.next().unwrap_or("");
        let timing = format!("{start}->{end}");

        let plain = strip_subtitle_tags(text);
        let plain_norm = plain.split_whitespace().collect::<Vec<_>>().join(" ");
        let is_ass_draw = strip_ass_drawings
            && (text.contains("\\p1") || text.contains("\\p2") || text.contains("\\p4"))
            && text.len() > 350;
        if is_ass_draw || looks_like_ass_drawing_or_filler(&plain, text) {
            dropped_drawing_cues += 1;
            continue;
        }
        if plain_norm.is_empty() {
            continue;
        }

        if !seen_pairs.insert((timing.clone(), plain_norm)) {
            deduped_cues += 1;
            continue;
        }
        let cnt = timing_counts.entry(timing).or_insert(0);
        if *cnt >= MAX_CUES_PER_TIMING {
            capped_cues += 1;
            continue;
        }
        *cnt += 1;

        kept_cues += 1;
        out_lines.push(line.to_string());
    }

    let should_replace = dropped_drawing_cues > 0 || deduped_cues > 50 || capped_cues > 0;
    SanitizeReport {
        output: format!("{}\n", out_lines.join("\n")),
        total_cues,
        kept_cues,
        dropped_drawing_cues,
        deduped_cues,
        capped_cues,
        should_replace,
    }
}

fn cache_key(media_path: &str, file_len: u64, sub_order_idx: usize, codec: &str) -> String {
    let mut h = Sha256::new();
    h.update(media_path.as_bytes());
    h.update(b"|");
    h.update(file_len.to_le_bytes());
    h.update(b"|");
    h.update(sub_order_idx.to_le_bytes());
    h.update(b"|");
    h.update(codec.as_bytes());
    hex::encode(h.finalize())
}

pub fn sanitized_subs_dir(_paths: &AppPaths) -> PathBuf {
    temp_subs_dir()
}

pub fn temp_subs_dir() -> PathBuf {
    std::env::temp_dir().join("keplr_subs")
}

/// Removes all temporary sanitized subtitle files in `%TEMP%/keplr_subs` and any legacy
/// `sanitized_subs` cache folder inside Keplr's app data directory.
pub fn cleanup_temp_subs_dir(paths: &AppPaths) {
    let tmp = temp_subs_dir();
    if tmp.is_dir() {
        let _ = fs::remove_dir_all(&tmp);
    }
    let legacy = paths.cache_dir.join("sanitized_subs");
    if legacy.is_dir() {
        let _ = fs::remove_dir_all(&legacy);
    }
}

/// Checks an embedded subtitle track for corrupted drawing floods, writing any temporary
/// replacement file strictly inside OS `%TEMP%/keplr_subs` (zero persistent cache in Keplr's folder).
/// Returns `Ok(Some(clean_path))` when a sanitized replacement should be loaded via `sub-add`,
/// or `Ok(None)` when the original track is clean or cannot be inspected.
pub fn prepare_sanitized_subtitle(
    media_path: &str,
    sub_order_idx: usize,
    codec: &str,
    strip_ass_drawings: bool,
    configured_ffmpeg: &str,
    _paths: &AppPaths,
) -> anyhow::Result<Option<PathBuf>> {
    let is_ass = matches!(codec, "ass" | "ssa");
    let is_srt = matches!(codec, "subrip" | "srt");
    if !is_ass && !is_srt {
        return Ok(None);
    }

    let src_path = Path::new(media_path);
    let meta = fs::metadata(src_path)?;
    if !meta.is_file() {
        return Ok(None);
    }

    let cache_dir = temp_subs_dir();
    let _ = fs::create_dir_all(&cache_dir);

    let key = cache_key(
        media_path,
        meta.len(),
        sub_order_idx,
        if is_ass && strip_ass_drawings { "ass-strip" } else { codec },
    );
    let ext = if is_ass { "ass" } else { "srt" };
    let clean_path = cache_dir.join(format!("{key}.{ext}"));

    if clean_path.is_file() {
        return Ok(Some(clean_path));
    }

    let exe_dir = std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(Path::to_path_buf))
        .unwrap_or_default();
    let Some(ffmpeg_bin) = resolve_binary(configured_ffmpeg, &exe_dir, "ffmpeg") else {
        return Ok(None);
    };

    let tmp_raw = cache_dir.join(format!("{key}.raw.{ext}"));
    let map_spec = format!("0:s:{sub_order_idx}");
    let mut cmd = Command::new(ffmpeg_bin);
    cmd.args([
        "-y",
        "-v",
        "error",
        "-i",
        media_path,
        "-map",
        &map_spec,
        "-c:s",
        "copy",
        &tmp_raw.to_string_lossy(),
    ]);
    #[cfg(windows)]
    cmd.creation_flags(CREATE_NO_WINDOW);

    let status = cmd.status()?;
    if !status.success() || !tmp_raw.is_file() {
        let _ = fs::remove_file(&tmp_raw);
        return Ok(None);
    }

    let raw_bytes = fs::read(&tmp_raw)?;
    let _ = fs::remove_file(&tmp_raw);
    let raw_text = String::from_utf8_lossy(&raw_bytes);

    let report = if is_ass {
        sanitize_ass_text(&raw_text, strip_ass_drawings)
    } else {
        sanitize_srt_text(&raw_text)
    };

    if report.should_replace && report.kept_cues > 0 {
        fs::write(&clean_path, report.output.as_bytes())?;
        tracing::info!(
            "Sanitized subtitle track 0:s:{} into temp (dropped {} drawing cues, deduped {}, capped {}, kept {} cues)",
            sub_order_idx,
            report.dropped_drawing_cues,
            report.deduped_cues,
            report.capped_cues,
            report.kept_cues
        );
        return Ok(Some(clean_path));
    }

    Ok(None)
}

/// Checks an external `.srt` / `.ass` subtitle file directly in Rust (without FFmpeg),
/// storing any repaired file only as a temporary file in OS `%TEMP%/keplr_subs`.
pub fn prepare_sanitized_external_subtitle(
    sub_path: &str,
    codec: &str,
    strip_ass_drawings: bool,
    _paths: &AppPaths,
) -> anyhow::Result<Option<PathBuf>> {
    let p = Path::new(sub_path);
    let cache_dir = temp_subs_dir();
    if p.starts_with(&cache_dir) {
        return Ok(None);
    }
    let meta = fs::metadata(p)?;
    if !meta.is_file() {
        return Ok(None);
    }
    let is_ass = matches!(codec, "ass" | "ssa")
        || p.extension().and_then(|e| e.to_str()).map(|e| matches!(e.to_ascii_lowercase().as_str(), "ass" | "ssa")).unwrap_or(false);
    let is_srt = matches!(codec, "subrip" | "srt")
        || p.extension().and_then(|e| e.to_str()).map(|e| e.eq_ignore_ascii_case("srt")).unwrap_or(false);
    if !is_ass && !is_srt {
        return Ok(None);
    }
    // Small normal external subtitle files (<150 KB) never trigger drawing-flood freezes
    if meta.len() < 150_000 {
        return Ok(None);
    }

    let _ = fs::create_dir_all(&cache_dir);
    let key = cache_key(sub_path, meta.len(), usize::MAX, if is_ass && strip_ass_drawings { "ext-ass-strip" } else { "ext" });
    let ext = if is_ass { "ass" } else { "srt" };
    let clean_path = cache_dir.join(format!("{key}.{ext}"));

    if clean_path.is_file() {
        return Ok(Some(clean_path));
    }

    let raw_bytes = fs::read(p)?;
    let raw_text = String::from_utf8_lossy(&raw_bytes);
    let report = if is_ass {
        sanitize_ass_text(&raw_text, strip_ass_drawings)
    } else {
        sanitize_srt_text(&raw_text)
    };
    if report.should_replace && report.kept_cues > 0 {
        fs::write(&clean_path, report.output.as_bytes())?;
        return Ok(Some(clean_path));
    }
    Ok(None)
}
