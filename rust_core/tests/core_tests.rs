use keplr_core::audio::equalizer::{build_mpv_equalizer_af, EqualizerState};
use keplr_core::clipping::{build_ffmpeg_args, precision_advisory, ClipRequest, RecordingMode};
use keplr_core::database::Database;
use keplr_core::iptv::EpgStore;
use keplr_core::playlist::parsers::{
    format_m3u8, format_pls, format_xspf, parse_m3u_stream, parse_pls_stream, parse_xspf_stream,
    ParsedPlaylistEntry,
};
use keplr_core::playlist::store::{PlaylistQuery, PlaylistStore};
use keplr_core::plugins::{semver_gte, PluginManager};
use keplr_core::settings::SettingsStore;
use keplr_core::shortcuts::ShortcutManager;
use keplr_core::themes::ThemeAndLayoutManager;
use std::io::Cursor;
use std::sync::atomic::AtomicBool;
use std::time::Instant;

fn temp_dir(name: &str) -> std::path::PathBuf {
    let dir = std::env::temp_dir().join(format!(
        "keplr_test_{name}_{}",
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

#[test]
fn test_m3u_pls_xspf_roundtrip_and_resilience() {
    let m3u = b"#EXTM3U\n#EXTINF:125 tvg-id=\"ch1\" tvg-name=\"Keplr One\" tvg-logo=\"https://img/1.png\" group-title=\"News\",Keplr One HD\n#EXTVLCOPT:http-user-agent=CustomUA/2.0\nhttps://stream.example.com/live.m3u8\n\nhttps://fallback.example.com/raw.mp4\n";
    let mut parsed = Vec::new();
    let count = parse_m3u_stream(Cursor::new(m3u), |e| {
        parsed.push(e);
        true
    })
    .unwrap();
    assert_eq!(count, 2);
    assert_eq!(parsed[0].title, "Keplr One HD");
    assert_eq!(parsed[0].group_title, "News");
    assert_eq!(parsed[0].tvg_id, "ch1");
    assert_eq!(parsed[0].user_agent, "CustomUA/2.0");
    assert_eq!(parsed[1].title, "raw.mp4");

    // PLS roundtrip
    let pls_text = format_pls(&parsed);
    let mut pls_out = Vec::new();
    parse_pls_stream(Cursor::new(pls_text.as_bytes()), |e| {
        pls_out.push(e);
        true
    })
    .unwrap();
    assert_eq!(pls_out.len(), 2);
    assert_eq!(pls_out[0].url, "https://stream.example.com/live.m3u8");

    // XSPF roundtrip
    let xspf_text = format_xspf(&parsed);
    let mut xspf_out = Vec::new();
    parse_xspf_stream(Cursor::new(xspf_text.as_bytes()), |e| {
        xspf_out.push(e);
        true
    })
    .unwrap();
    assert_eq!(xspf_out.len(), 2);
    assert_eq!(xspf_out[0].group_title, "News");

    let m3u8_out = format_m3u8(&parsed);
    assert!(m3u8_out.starts_with("#EXTM3U"));
}

#[test]
fn test_50000_playlist_sqlite_virtual_paging_and_fts5() {
    let dir = temp_dir("50k_pl");
    let db = Database::open(&dir.join("test.db")).unwrap();
    let store = PlaylistStore::new(db);
    let pid = store.create_playlist("Massive IPTV", "Sports", "", "iptv").unwrap();

    let mut entries = Vec::with_capacity(50_000);
    for i in 0..50_000 {
        entries.push(ParsedPlaylistEntry {
            title: if i == 42_123 {
                "Ultra Special Championship Feed".into()
            } else {
                format!("Channel #{i:05} Live")
            },
            url: format!("https://cdn.example.net/ch/{i}.ts"),
            duration_sec: -1.0,
            group_title: if i % 2 == 0 { "Sports".into() } else { "Movies".into() },
            ..Default::default()
        });
    }

    let t0 = Instant::now();
    let inserted = store
        .insert_entries_batched(pid, &entries, &AtomicBool::new(false), |_| {})
        .unwrap();
    let elapsed = t0.elapsed();
    assert_eq!(inserted, 50_000);
    println!("Inserted 50,000 entries + FTS5 index in {:?}", elapsed);

    // Virtualized page query near the end
    let page = store
        .query_page(&PlaylistQuery {
            playlist_id: Some(pid),
            search: String::new(),
            group: "All".into(),
            favorites_only: false,
            recent_only: false,
            sort_by: "position".into(),
            offset: 49_950,
            limit: 50,
        })
        .unwrap();
    assert_eq!(page.total, 50_000);
    assert_eq!(page.items.len(), 50);
    assert_eq!(page.items[0].position, 49_950);

    // FTS5 search query across 50,000 rows
    let search_res = store
        .query_page(&PlaylistQuery {
            playlist_id: Some(pid),
            search: "Championship".into(),
            group: "All".into(),
            favorites_only: false,
            recent_only: false,
            sort_by: "position".into(),
            offset: 0,
            limit: 20,
        })
        .unwrap();
    assert_eq!(search_res.total, 1);
    assert_eq!(search_res.items[0].title, "Ultra Special Championship Feed");

    let _ = std::fs::remove_dir_all(&dir);
}

#[test]
fn test_xmltv_epg_resilience_and_now_next() {
    let db = Database::in_memory_for_test().unwrap();
    let epg = EpgStore::new(db);
    let now = chrono::Utc::now();
    let start = (now - chrono::Duration::minutes(15)).format("%Y%m%d%H%M%S +0000");
    let mid = (now + chrono::Duration::minutes(15)).format("%Y%m%d%H%M%S +0000");
    let end = (now + chrono::Duration::minutes(45)).format("%Y%m%d%H%M%S +0000");

    let xml = format!(
        r#"<?xml version="1.0" encoding="UTF-8"?>
        <tv>
          <channel id="keplr.hd"><display-name>Keplr HD</display-name><icon src="https://img/keplr.png"/></channel>
          <programme start="{start}" stop="{mid}" channel="keplr.hd">
            <title>Evening News</title>
            <desc>Live coverage</desc>
            <category>News</category>
          </programme>
          <programme start="{mid}" stop="{end}" channel="keplr.hd">
            <title>Sci-Fi Feature</title>
          </programme>
          <programme start="INVALID_DATE" channel="keplr.hd">
            <title>Corrupt Entry</title>
          </programme>
        </tv>"#
    );

    let (ch, pr) = epg.import_xmltv_bytes(xml.as_bytes()).unwrap();
    assert_eq!(ch, 1);
    assert_eq!(pr, 2); // Corrupt date ignored safely

    let guide = epg.now_and_next("keplr.hd").unwrap();
    assert_eq!(guide.current.unwrap().title, "Evening News");
    assert_eq!(guide.next.unwrap().title, "Sci-Fi Feature");
}

#[test]
fn test_clipping_ffmpeg_commands_and_advisories() {
    let copy_req = ClipRequest {
        mode: RecordingMode::LocalLosslessCopy,
        source: "C:\\Videos\\movie.mkv".into(),
        output_path: "C:\\Out\\clip.mp4".into(),
        start_sec: Some(12.5),
        end_sec: Some(28.0),
        format: "mp4".into(),
        video_codec: "libx264".into(),
        audio_codec: "aac".into(),
        crf: 18,
        user_agent: None,
    };
    let args = build_ffmpeg_args(&copy_req).unwrap();
    assert!(args.contains(&"-c".to_string()));
    assert!(args.contains(&"copy".to_string()));
    assert!(args.contains(&"+faststart".to_string()));
    assert!(precision_advisory(RecordingMode::LocalLosslessCopy).contains("keyframe"));

    let live_req = ClipRequest {
        mode: RecordingMode::LiveStreamCapture,
        source: "https://example.com/live.m3u8".into(),
        output_path: "C:\\Out\\live.ts".into(),
        start_sec: None,
        end_sec: None,
        format: "ts".into(),
        video_codec: String::new(),
        audio_codec: String::new(),
        crf: 18,
        user_agent: Some("KeplrUA".into()),
    };
    let live_args = build_ffmpeg_args(&live_req).unwrap();
    assert!(live_args.contains(&"-reconnect".to_string()));
    assert!(live_args.contains(&"KeplrUA".to_string()));
}

#[test]
fn test_settings_themes_shortcuts_equalizer_and_plugins() {
    let dir = temp_dir("sys");
    let settings = SettingsStore::load_or_create(&dir.join("settings.json")).unwrap();
    settings.set("audio.volume".into(), serde_json::json!(65)).unwrap();
    settings.set("appearance.interfaceMode".into(), serde_json::json!("compact")).unwrap();
    assert_eq!(settings.get_str("appearance.interfaceMode", ""), "standard");
    assert!((settings.get_f64("subtitles.scale", 0.0) - 1.0).abs() < 0.001);
    assert_eq!(settings.get_i64("subtitles.fontSize", 0), 42);
    assert_eq!(settings.get_str("subtitles.assOverride", ""), "strip");
    assert!(!settings.get_bool("video.hdrPassthrough", true));

    // Verify legacy saved config migration (fontSize < 32, scale < 0.85, or assOverride "force"/"scale"/"no" -> 42, 1.0, "strip")
    let legacy_path = dir.join("legacy_settings.json");
    std::fs::write(
        &legacy_path,
        r#"{"subtitles.fontSize": 18, "subtitles.scale": 0.55, "subtitles.assOverride": "force", "subtitles.scaleVersion": 5}"#,
    ).unwrap();
    let migrated = SettingsStore::load_or_create(&legacy_path).unwrap();
    assert_eq!(migrated.get_i64("subtitles.fontSize", 0), 42);
    assert!((migrated.get_f64("subtitles.scale", 0.0) - 1.0).abs() < 0.001);
    assert_eq!(migrated.get_i64("subtitles.scalePercent", 0), 100);
    assert_eq!(migrated.get_str("subtitles.assOverride", ""), "strip");
    let backup_path = dir.join("backup.json");
    settings.export_backup(&backup_path).unwrap();
    settings.reset_all().unwrap();
    assert_eq!(settings.get_i64("audio.volume", 85), 85);
    settings.import_backup(&backup_path).unwrap();
    assert_eq!(settings.get_i64("audio.volume", 85), 65);

    std::fs::create_dir_all(dir.join("themes")).unwrap();
    std::fs::create_dir_all(dir.join("layouts")).unwrap();
    let tl = ThemeAndLayoutManager::initialize(
        &dir.join("themes"),
        &dir.join("layouts"),
        "keplr-oled",
        "minimal",
    );
    assert_eq!(tl.active_theme().id, "keplr-oled");
    assert_eq!(tl.active_layout().id, "minimal");
    let neutral_dark = tl.apply_theme("keplr-dark").unwrap();
    assert_eq!(neutral_dark.bg_base, "#111214");
    assert_eq!(neutral_dark.bg_elevated, "#18191C");
    assert_eq!(neutral_dark.accent_primary, "#3B82F6");
    let glass_dark = tl.apply_theme("keplr-glass-dark").unwrap();
    assert!((glass_dark.transparency_percent - 62.0).abs() < 0.01);
    assert!((glass_dark.panel_opacity - 0.38).abs() < 0.01);
    assert!((keplr_core::playback::engine::normalize_sub_scale(100.0) - 1.0).abs() < 0.001);
    assert!((keplr_core::playback::engine::normalize_sub_scale(200.0) - 2.0).abs() < 0.001);
    assert!((keplr_core::playback::engine::normalize_sub_scale(2.8) - 2.0).abs() < 0.001);
    assert!((keplr_core::playback::engine::normalize_sub_scale(0.1) - 0.5).abs() < 0.001);
    assert!((keplr_core::playback::engine::normalize_sub_font_size(200.0) - 64.0).abs() < 0.001);
    assert!((keplr_core::playback::engine::normalize_sub_font_size(6.0) - 24.0).abs() < 0.001);

    let sc = ShortcutManager::load_or_create(&dir.join("shortcuts.json"));
    assert!(sc.find_conflict("playback.stop", "Space").is_some());
    assert!(sc.set_shortcut("playback.stop", "Space", false).is_err());
    assert!(sc.set_shortcut("playback.stop", "Ctrl+Shift+X", false).is_ok());

    let eq = EqualizerState {
        enabled: true,
        preset: "Bass".into(),
        bands: [6.0, 4.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
    };
    let af = build_mpv_equalizer_af(&eq);
    assert!(af.starts_with("lavfi=[equalizer=f=31"));

    let mut sample_theme = tl.active_theme();
    sample_theme.id = "plugin-cyberglass".into();
    sample_theme.name = "Cyberglass Neon (Plugin)".into();
    let db = Database::open(&dir.join("plug.db")).unwrap();
    let pm = PluginManager::initialize(&dir.join("plugins"), db, tl);
    assert!(semver_gte("1.2.0", "1.0.0"));
    assert!(!semver_gte("0.9.0", "1.0.0"));
    // Fresh player starts clean with zero preinstalled plugins
    assert!(pm.list().is_empty());

    // Verify theme plugin installation & ui.theme permission isolation
    let theme_src = dir.join("theme_src");
    std::fs::create_dir_all(&theme_src).unwrap();
    std::fs::write(
        theme_src.join("manifest.json"),
        serde_json::to_string_pretty(&serde_json::json!({
            "id": "keplr.theme.cyberglass",
            "name": "Cyberglass Neon Theme Pack",
            "version": "1.0.0",
            "minAppVersion": "1.0.0",
            "author": "Keplr Community",
            "description": "Theme pack plugin test",
            "category": "themes",
            "permissions": ["ui.theme"],
            "themePayload": sample_theme
        })).unwrap(),
    ).unwrap();
    pm.install_folder(&theme_src).unwrap();
    let info = pm.set_enabled("keplr.theme.cyberglass", true).unwrap();
    assert!(info.last_error.contains("missing 'ui.theme'"));
    let info2 = pm.set_permission("keplr.theme.cyberglass", "ui.theme", true).unwrap();
    assert!(info2.last_error.is_empty());

    // Verify standalone drop-in plugin folder/archive installation, path traversal guard, and permissions
    let sample_src = dir.join("sample_src");
    std::fs::create_dir_all(&sample_src).unwrap();
    std::fs::write(
        sample_src.join("manifest.json"),
        serde_json::to_string_pretty(&serde_json::json!({
            "id": "org.test.standalone",
            "name": "Standalone Test Plugin",
            "version": "1.2.0",
            "minAppVersion": "1.0.0",
            "author": "Test",
            "description": "Drop-in QML plugin test",
            "category": "streaming",
            "entryQml": "Main.qml",
            "overlayQml": "Overlay.qml",
            "permissions": ["ui.panel", "ui.overlay", "network.http", "streaming.provide"],
            "defaultConfig": { "serverUrl": "" }
        })).unwrap(),
    ).unwrap();
    std::fs::write(sample_src.join("Main.qml"), "import QtQuick\nItem {}\n").unwrap();
    std::fs::write(sample_src.join("Overlay.qml"), "import QtQuick\nItem {}\n").unwrap();

    let installed = pm.install_folder(&sample_src).unwrap();
    assert_eq!(installed.manifest.id, "org.test.standalone");
    assert!(!installed.enabled);
    assert!(pm.require_active("org.test.standalone", &["network.http"]).is_err());

    let missing_perm = pm.set_enabled("org.test.standalone", true).unwrap();
    assert!(missing_perm.last_error.contains("ui.panel"));

    let enabled_all = pm.enable_with_manifest_permissions("org.test.standalone").unwrap();
    assert!(enabled_all.last_error.is_empty());
    assert!(pm.require_active("org.test.standalone", &["network.http", "streaming.provide"]).is_ok());
    assert!(pm.resolve_safe_path("org.test.standalone", "Main.qml").is_ok());
    assert!(pm.resolve_safe_path("org.test.standalone", "../escape.qml").is_err());

    pm.merge_config("org.test.standalone", serde_json::json!({ "serverUrl": "https://example.org" })).unwrap();
    assert_eq!(pm.get_plugin("org.test.standalone").unwrap().config.get("serverUrl").and_then(|v| v.as_str()), Some("https://example.org"));
    pm.uninstall_plugin("org.test.standalone").unwrap();
    assert!(pm.get_plugin("org.test.standalone").is_none());

    let _ = std::fs::remove_dir_all(&dir);
}

#[test]
fn test_subtitle_drawing_flood_sanitizer() {
    use keplr_core::playback::sub_sanitizer::{sanitize_ass_text, sanitize_srt_text};

    // Build an SRT payload matching the real-world broken ASS-to-SRT conversion:
    // 250 huge 30KB raw coordinate drawing blocks + BSOD filler + color shadow duplicates + actual dialogue
    let draw_coords = "m 729.91 70.99 b 729.91 71.66 729.91 72.32 729.91 72.99 ".repeat(400);
    let mut heavy_srt = String::new();
    let mut idx = 1usize;
    for i in 0..250 {
        heavy_srt.push_str(&format!(
            "{idx}\n00:12:27,970 --> 00:12:32,980\n<font face=\"Angie-Bold\" size=\"66\"><b>{{\\an7}}<font color=\"#{:06x}\">{draw_coords}\\p0</font></b></font>\n\n",
            0x10101 + i
        ));
        idx += 1;
    }
    heavy_srt.push_str(&format!(
        "{idx}\n00:12:27,970 --> 00:12:32,980\n<font face=\"BSOD\">bbbbbbbbbbbbbbbb</font>\n\n"
    ));
    idx += 1;
    heavy_srt.push_str(&format!(
        "{idx}\n00:12:27,970 --> 00:12:32,980\n<font color=\"#f6f3f1\">Declassified Information</font>\n\n"
    ));
    idx += 1;
    heavy_srt.push_str(&format!(
        "{idx}\n00:12:27,970 --> 00:12:32,980\n<font color=\"#e0e0e0\">Eldian \"demons\" are made to wear armbands.</font>\n\n"
    ));

    let rep = sanitize_srt_text(&heavy_srt);
    assert!(rep.should_replace);
    assert_eq!(rep.dropped_drawing_cues, 251);
    assert_eq!(rep.kept_cues, 2);
    assert!(rep.output.contains("Declassified Information"));
    assert!(rep.output.contains("Eldian \"demons\""));
    assert!(!rep.output.contains("729.91"));

    // Normal clean SRT should remain completely untouched (`should_replace == false`)
    let clean_srt = "1\n00:00:01,000 --> 00:00:04,000\nHello world!\n\n2\n00:00:05,000 --> 00:00:08,000\nSecond line.\n";
    let clean_rep = sanitize_srt_text(clean_srt);
    assert!(!clean_rep.should_replace);
    assert_eq!(clean_rep.kept_cues, 2);

    // ASS payload with `\p1` vector drawings gets sanitized when `strip_ass_drawings == true`
    let heavy_ass = format!(
        "[Script Info]\nScriptType: v4.00+\n\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,0:12:27.97,0:12:32.98,Default,,0,0,0,,{{\\p1}}{draw_coords}{{\\p0}}\nDialogue: 0,0:12:27.97,0:12:32.98,Default,,0,0,0,,Normal dialogue survives\n"
    );
    let ass_rep = sanitize_ass_text(&heavy_ass, true);
    assert!(ass_rep.should_replace);
    assert_eq!(ass_rep.dropped_drawing_cues, 1);
    assert_eq!(ass_rep.kept_cues, 1);
    assert!(ass_rep.output.contains("Normal dialogue survives"));
}
