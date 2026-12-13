use crate::app::state::AppCore;
use crate::audio::equalizer::{build_mpv_equalizer_af, equalizer_presets, EqualizerState};
use crate::clipping::{precision_advisory, ClipRequest, RecordingMode};
use crate::playlist::parsers::ParsedPlaylistEntry;
use crate::playlist::store::PlaylistQuery;
use crate::subtitles::find_local_subtitles;
use crate::themes::{LayoutPreset, ThemeDefinition};
use crate::updates::UpdateManifest;
use serde::Serialize;
use serde_json::{json, Map, Value};
use std::ffi::{CStr, CString};
use std::os::raw::{c_char, c_int, c_void};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

pub struct KeplrCoreHandle {
    core: Arc<AppCore>,
}

type KeplrEventCallback = extern "C" fn(event_name: *const c_char, payload_json: *const c_char, user_data: *mut c_void);

#[derive(Clone, Copy)]
struct SendUserData(*mut c_void);
unsafe impl Send for SendUserData {}
unsafe impl Sync for SendUserData {}

fn cstr(ptr: *const c_char) -> String {
    if ptr.is_null() {
        return String::new();
    }
    unsafe { CStr::from_ptr(ptr) }.to_string_lossy().into_owned()
}

fn to_raw_json(val: Value) -> *mut c_char {
    let s = serde_json::to_string(&val).unwrap_or_else(|_| "{\"ok\":false,\"error\":\"json error\"}".into());
    CString::new(s)
        .unwrap_or_else(|_| CString::new("{\"ok\":false,\"error\":\"nul byte\"}").unwrap())
        .into_raw()
}

fn ok_val<T: Serialize>(data: T) -> *mut c_char {
    to_raw_json(json!({ "ok": true, "data": data }))
}

fn err_val(msg: impl ToString) -> *mut c_char {
    to_raw_json(json!({ "ok": false, "error": msg.to_string() }))
}

#[no_mangle]
pub extern "C" fn keplr_core_create() -> *mut KeplrCoreHandle {
    let paths = crate::app::paths::AppPaths::initialize();
    let _guard = crate::utils::logging::init_logging(&paths.logs_dir);
    // Keep guard alive for process lifetime
    std::mem::forget(_guard);

    match AppCore::initialize() {
        Ok(core) => Box::into_raw(Box::new(KeplrCoreHandle { core })),
        Err(e) => {
            tracing::error!("Failed to initialize AppCore: {e}");
            std::ptr::null_mut()
        }
    }
}

#[no_mangle]
pub extern "C" fn keplr_core_destroy(handle: *mut KeplrCoreHandle) {
    if !handle.is_null() {
        let boxed = unsafe { Box::from_raw(handle) };
        boxed.core.shutdown();
    }
}

#[no_mangle]
pub extern "C" fn keplr_core_set_event_callback(
    handle: *mut KeplrCoreHandle,
    cb: Option<KeplrEventCallback>,
    user_data: *mut c_void,
) {
    if handle.is_null() {
        return;
    }
    let h = unsafe { &*handle };
    if let Some(callback) = cb {
        let ud = SendUserData(user_data);
        h.core.events.set_sink(Arc::new(move |ev_name, payload| {
            let ud_copy = ud;
            let Ok(c_ev) = CString::new(ev_name) else { return };
            let Ok(c_pay) = CString::new(payload) else { return };
            callback(c_ev.as_ptr(), c_pay.as_ptr(), ud_copy.0);
        }));
    } else {
        h.core.events.clear_sink();
    }
}

#[no_mangle]
pub extern "C" fn keplr_core_mpv_handle(handle: *mut KeplrCoreHandle) -> *mut c_void {
    if handle.is_null() {
        return std::ptr::null_mut();
    }
    let h = unsafe { &*handle };
    h.core.mpv.raw_handle().cast()
}

#[no_mangle]
pub extern "C" fn keplr_core_load_file(
    handle: *mut KeplrCoreHandle,
    path_or_url: *const c_char,
    title_override: *const c_char,
    start_at_sec: f64,
) -> c_int {
    if handle.is_null() {
        return -1;
    }
    let h = unsafe { &*handle };
    h.core.theme_audio.stop();
    h.core.thumbnails.invalidate_pending();
    let p = cstr(path_or_url);
    let t = cstr(title_override);
    let title = if t.is_empty() { None } else { Some(t) };
    let start = if start_at_sec >= 0.0 { Some(start_at_sec) } else { None };
    match h.core.mpv.load_file(&p, title, start) {
        Ok(()) => 0,
        Err(e) => {
            h.core.events.emit("playback://error", &e.to_string());
            -1
        }
    }
}

#[no_mangle]
pub extern "C" fn keplr_core_toggle_pause(handle: *mut KeplrCoreHandle) {
    if !handle.is_null() {
        let _ = unsafe { &*handle }.core.mpv.toggle_pause();
    }
}

#[no_mangle]
pub extern "C" fn keplr_core_play(handle: *mut KeplrCoreHandle) {
    if !handle.is_null() {
        let _ = unsafe { &*handle }.core.mpv.play();
    }
}

#[no_mangle]
pub extern "C" fn keplr_core_pause(handle: *mut KeplrCoreHandle) {
    if !handle.is_null() {
        let _ = unsafe { &*handle }.core.mpv.pause();
    }
}

#[no_mangle]
pub extern "C" fn keplr_core_stop(handle: *mut KeplrCoreHandle) {
    if !handle.is_null() {
        let h = unsafe { &*handle };
        h.core.thumbnails.invalidate_pending();
        let _ = h.core.mpv.stop();
    }
}

#[no_mangle]
pub extern "C" fn keplr_core_seek_abs(handle: *mut KeplrCoreHandle, seconds: f64) {
    if !handle.is_null() {
        let _ = unsafe { &*handle }.core.mpv.seek_absolute(seconds);
    }
}

#[no_mangle]
pub extern "C" fn keplr_core_seek_rel(handle: *mut KeplrCoreHandle, delta: f64) {
    if !handle.is_null() {
        let _ = unsafe { &*handle }.core.mpv.seek_relative(delta);
    }
}

#[no_mangle]
pub extern "C" fn keplr_core_set_volume(handle: *mut KeplrCoreHandle, volume: i64) {
    if !handle.is_null() {
        let _ = unsafe { &*handle }.core.mpv.set_volume(volume);
    }
}

#[no_mangle]
pub extern "C" fn keplr_core_toggle_mute(handle: *mut KeplrCoreHandle) {
    if !handle.is_null() {
        let _ = unsafe { &*handle }.core.mpv.toggle_mute();
    }
}

#[no_mangle]
pub extern "C" fn keplr_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe { drop(CString::from_raw(ptr)) };
    }
}

#[no_mangle]
pub extern "C" fn keplr_core_invoke(
    handle: *mut KeplrCoreHandle,
    method: *const c_char,
    args_json: *const c_char,
) -> *mut c_char {
    if handle.is_null() {
        return err_val("Null KeplrCoreHandle");
    }
    let core = &unsafe { &*handle }.core;
    let m = cstr(method);
    let raw_args = cstr(args_json);
    let args: Value = if raw_args.trim().is_empty() {
        Value::Object(Map::new())
    } else {
        match serde_json::from_str(&raw_args) {
            Ok(v) => v,
            Err(e) => return err_val(format!("Invalid args JSON: {e}")),
        }
    };

    match dispatch_invoke(core, &m, args) {
        Ok(val) => ok_val(val),
        Err(e) => err_val(e),
    }
}

fn dispatch_invoke(core: &Arc<AppCore>, method: &str, args: Value) -> anyhow::Result<Value> {
    let str_arg = |k: &str| args.get(k).and_then(|v| v.as_str()).unwrap_or("").to_string();
    let opt_str = |k: &str| args.get(k).and_then(|v| v.as_str()).map(str::to_string);
    let i64_arg = |k: &str| args.get(k).and_then(|v| v.as_i64());
    let f64_arg = |k: &str| args.get(k).and_then(|v| v.as_f64());
    let bool_arg = |k: &str| args.get(k).and_then(|v| v.as_bool());

    match method {
        // --- Playback ---
        "playback.state" => Ok(serde_json::to_value(core.mpv.state_snapshot())?),
        "playback.stats" => Ok(serde_json::to_value(core.mpv.stats_snapshot())?),
        "playback.frameStep" => {
            if bool_arg("forward").unwrap_or(true) {
                core.mpv.frame_step_forward()?;
            } else {
                core.mpv.frame_step_backward()?;
            }
            Ok(Value::Null)
        }
        "playback.setSpeed" => {
            core.mpv.set_speed(f64_arg("speed").unwrap_or(1.0))?;
            Ok(Value::Null)
        }
        "playback.setAudioTrack" => {
            core.mpv.set_audio_track(i64_arg("id").unwrap_or(1))?;
            Ok(Value::Null)
        }
        "playback.audioDevices" => {
            let raw = core.mpv.get_mpv_property("audio-device-list").unwrap_or_else(|| "[]".into());
            let parsed: Value = serde_json::from_str(&raw).unwrap_or_else(|_| json!([]));
            Ok(parsed)
        }
        "playback.setAudioDevice" => {
            let dev = str_arg("device");
            let val = if dev.is_empty() { "auto".to_string() } else { dev };
            core.mpv.set_mpv_property("audio-device", &val)?;
            let _ = core.settings.set("audio.device".into(), Value::String(val));
            Ok(Value::Null)
        }
        "playback.cycleAudio" => { core.mpv.cycle_audio_track()?; Ok(Value::Null) }
        "playback.setSubtitleTrack" => {
            core.mpv.set_subtitle_track(i64_arg("id").unwrap_or(1))?;
            Ok(Value::Null)
        }
        "playback.cycleSubtitle" => { core.mpv.cycle_subtitle_track()?; Ok(Value::Null) }
        "playback.setSubtitlesVisible" => {
            core.mpv.set_subtitles_visible(bool_arg("visible").unwrap_or(true))?;
            Ok(Value::Null)
        }
        "playback.addExternalSubtitle" => {
            core.mpv.add_external_subtitle(&str_arg("path"))?;
            Ok(Value::Null)
        }
        "playback.setDelays" => {
            if let Some(sd) = f64_arg("subDelay") { core.mpv.set_subtitle_delay(sd)?; }
            if let Some(ad) = f64_arg("audioDelay") { core.mpv.set_audio_delay(ad)?; }
            Ok(Value::Null)
        }
        "playback.toggleAbLoop" => { core.mpv.toggle_ab_loop()?; Ok(Value::Null) }
        "playback.setAbLoop" => {
            core.mpv.set_ab_loop(f64_arg("a"), f64_arg("b"))?;
            Ok(Value::Null)
        }
        "playback.setVideoAdjust" => {
            if let Some(r) = i64_arg("rotation") { core.mpv.set_rotation(r)?; }
            if let Some(ar) = opt_str("aspectRatio") { core.mpv.set_aspect_ratio(&ar)?; }
            if let Some(c) = opt_str("crop") { core.mpv.set_crop(&c)?; }
            if let Some(d) = opt_str("deinterlace") { core.mpv.set_deinterlace(&d)?; }
            if let Some(vf) = opt_str("vf") { core.mpv.set_video_filter(&vf)?; }
            Ok(Value::Null)
        }
        "playback.screenshot" => {
            let p = core.mpv.take_screenshot(bool_arg("includeSubs").unwrap_or(true))?;
            Ok(Value::String(p))
        }
        "playback.setMpvProperty" => {
            core.mpv.set_mpv_property(&str_arg("name"), &str_arg("value"))?;
            Ok(Value::Null)
        }
        "playback.getMpvProperty" => {
            Ok(core.mpv.get_mpv_property(&str_arg("name")).map(Value::String).unwrap_or(Value::Null))
        }
        "playback.runMpvCommand" => {
            let list: Vec<String> = serde_json::from_value(args.get("args").cloned().unwrap_or(json!([])))?;
            core.mpv.run_mpv_command(list)?;
            Ok(Value::Null)
        }
        "playback.history" => Ok(serde_json::to_value(core.mpv.recent_history(i64_arg("limit").unwrap_or(50)))?),
        "playback.clearHistory" => { core.mpv.clear_history()?; Ok(Value::Null) }
        "playback.discoverSidecarSubs" => Ok(serde_json::to_value(find_local_subtitles(&str_arg("mediaPath")))?),
        "playback.showOsd" => {
            core.mpv.show_osd(&str_arg("text"), i64_arg("durationMs").unwrap_or(2000));
            Ok(Value::Null)
        }

        // --- Settings ---
        "settings.getAll" => Ok(Value::Object(core.settings.all())),
        "settings.set" => {
            core.settings.set(str_arg("key"), args.get("value").cloned().unwrap_or(Value::Null))?;
            core.mpv.apply_settings();
            Ok(Value::Null)
        }
        "settings.patch" => {
            if let Some(obj) = args.get("patch").and_then(|v| v.as_object()) {
                core.settings.patch(obj.clone())?;
                core.mpv.apply_settings();
            }
            Ok(Value::Null)
        }
        "settings.resetAll" => {
            core.settings.reset_all()?;
            core.mpv.apply_settings();
            Ok(Value::Object(core.settings.all()))
        }
        "settings.exportBackup" => {
            core.settings.export_backup(&PathBuf::from(str_arg("path")))?;
            Ok(Value::Null)
        }
        "settings.importBackup" => {
            core.settings.import_backup(&PathBuf::from(str_arg("path")))?;
            core.mpv.apply_settings();
            Ok(Value::Object(core.settings.all()))
        }

        // --- Themes & Layouts ---
        "theme.getState" => Ok(json!({
            "active": core.theme_layout.active_theme(),
            "available": core.theme_layout.available_themes(),
        })),
        "theme.apply" => {
            let tid = str_arg("themeId");
            let t = core.theme_layout.apply_theme(&tid)?;
            let _ = core.settings.set("appearance.themeId".into(), Value::String(tid));
            Ok(serde_json::to_value(t)?)
        }
        "theme.updateActive" => {
            let t: ThemeDefinition = serde_json::from_value(args.get("theme").cloned().unwrap_or(Value::Null))?;
            Ok(serde_json::to_value(core.theme_layout.update_active_theme(t)?)?)
        }
        "theme.saveCustom" => {
            let t: ThemeDefinition = serde_json::from_value(args.get("theme").cloned().unwrap_or(Value::Null))?;
            Ok(serde_json::to_value(core.theme_layout.save_custom_theme(&str_arg("name"), t)?)?)
        }
        "theme.export" => { core.theme_layout.export_theme(&PathBuf::from(str_arg("path")))?; Ok(Value::Null) }
        "theme.import" => Ok(serde_json::to_value(core.theme_layout.import_theme(&PathBuf::from(str_arg("path")))?)?),

        "layout.getState" => Ok(json!({
            "active": core.theme_layout.active_layout(),
            "available": core.theme_layout.available_layouts(),
        })),
        "layout.apply" => {
            let lid = str_arg("layoutId");
            let l = core.theme_layout.apply_layout(&lid)?;
            let _ = core.settings.set("appearance.layoutId".into(), Value::String(lid));
            let _ = core.settings.set("appearance.interfaceMode".into(), Value::String(l.interface_mode.clone()));
            Ok(serde_json::to_value(l)?)
        }
        "layout.updateActive" => {
            let l: LayoutPreset = serde_json::from_value(args.get("layout").cloned().unwrap_or(Value::Null))?;
            Ok(serde_json::to_value(core.theme_layout.update_active_layout(l)?)?)
        }
        "layout.saveCustom" => {
            let l: LayoutPreset = serde_json::from_value(args.get("layout").cloned().unwrap_or(Value::Null))?;
            Ok(serde_json::to_value(core.theme_layout.save_custom_layout(&str_arg("name"), l)?)?)
        }
        "layout.restoreDefault" => Ok(serde_json::to_value(core.theme_layout.restore_default_layout()?)?),

        // --- Shortcuts ---
        "shortcuts.list" => Ok(serde_json::to_value(core.shortcuts.list())?),
        "shortcuts.findConflict" => Ok(serde_json::to_value(
            core.shortcuts.find_conflict(&str_arg("actionId"), &str_arg("keySeq")),
        )?),
        "shortcuts.set" => Ok(serde_json::to_value(core.shortcuts.set_shortcut(
            &str_arg("actionId"),
            &str_arg("keySeq"),
            bool_arg("force").unwrap_or(true),
        )?)?),
        "shortcuts.reset" => Ok(serde_json::to_value(core.shortcuts.reset_defaults()?)?),

        // --- Playlists ---
        "playlist.list" => Ok(serde_json::to_value(core.playlists.list_playlists()?)?),
        "playlist.create" => Ok(json!(core.playlists.create_playlist(
            &str_arg("name"),
            &str_arg("folder"),
            "",
            opt_str("kind").as_deref().unwrap_or("local")
        )?)),
        "playlist.delete" => { core.playlists.delete_playlist(i64_arg("playlistId").unwrap_or(0))?; Ok(Value::Null) }
        "playlist.rename" => {
            core.playlists.rename_playlist(i64_arg("playlistId").unwrap_or(0), &str_arg("name"), &str_arg("folder"))?;
            Ok(Value::Null)
        }
        "playlist.addItem" => {
            let id = core.playlists.add_single_item(
                i64_arg("playlistId").unwrap_or(0),
                ParsedPlaylistEntry {
                    title: str_arg("title"),
                    url: str_arg("url"),
                    group_title: str_arg("groupTitle"),
                    ..Default::default()
                },
            )?;
            Ok(json!(id))
        }
        "playlist.queryPage" => {
            let q: PlaylistQuery = serde_json::from_value(args.get("query").cloned().unwrap_or(args))?;
            Ok(serde_json::to_value(core.playlists.query_page(&q)?)?)
        }
        "playlist.listGroups" => Ok(serde_json::to_value(core.playlists.list_groups(i64_arg("playlistId"))?)?),
        "playlist.toggleFavorite" => Ok(json!(core.playlists.toggle_favorite(i64_arg("itemId").unwrap_or(0))?)),
        "playlist.markPlayed" => { core.playlists.mark_played(i64_arg("itemId").unwrap_or(0))?; Ok(Value::Null) }
        "playlist.reorder" => {
            core.playlists.reorder_item(
                i64_arg("playlistId").unwrap_or(0),
                i64_arg("fromPos").unwrap_or(0),
                i64_arg("toPos").unwrap_or(0),
            )?;
            Ok(Value::Null)
        }
        "playlist.export" => Ok(json!(core.playlists.export_playlist(
            i64_arg("playlistId").unwrap_or(0),
            &PathBuf::from(str_arg("destPath")),
            &str_arg("format")
        )?)),
        "playlist.importFile" => {
            let job_id = format!("imp-{}", chrono::Utc::now().timestamp_millis());
            let cancel = Arc::new(AtomicBool::new(false));
            core.import_cancels.lock().unwrap().insert(job_id.clone(), cancel.clone());

            let store = core.playlists.clone();
            let cancels = core.import_cancels.clone();
            let events = core.events.clone();
            let jid = job_id.clone();
            let file_path = str_arg("filePath");
            let name = opt_str("name");
            let folder = str_arg("folder");
            let kind = opt_str("kind").unwrap_or_else(|| "local".into());

            core.rt.spawn_blocking(move || {
                let res = store.import_from_file(
                    &PathBuf::from(&file_path),
                    name.as_deref(),
                    &folder,
                    &kind,
                    cancel.clone(),
                    |count| {
                        events.emit("playlist://import-progress", &json!({
                            "jobId": jid,
                            "status": "running",
                            "playlistId": Value::Null,
                            "importedCount": count,
                            "error": ""
                        }));
                    },
                );
                cancels.lock().unwrap().remove(&jid);
                match res {
                    Ok((pl_id, count)) => {
                        let st = if cancel.load(Ordering::Relaxed) { "cancelled" } else { "completed" };
                        events.emit("playlist://import-progress", &json!({
                            "jobId": jid,
                            "status": st,
                            "playlistId": pl_id,
                            "importedCount": count,
                            "error": ""
                        }));
                    }
                    Err(e) => {
                        events.emit("playlist://import-progress", &json!({
                            "jobId": jid,
                            "status": "failed",
                            "playlistId": Value::Null,
                            "importedCount": 0,
                            "error": e.to_string()
                        }));
                    }
                }
            });
            Ok(json!(job_id))
        }
        "playlist.importUrl" => {
            let job_id = format!("imp-url-{}", chrono::Utc::now().timestamp_millis());
            let cancel = Arc::new(AtomicBool::new(false));
            core.import_cancels.lock().unwrap().insert(job_id.clone(), cancel.clone());

            let store = core.playlists.clone();
            let cancels = core.import_cancels.clone();
            let events = core.events.clone();
            let ua = core.settings.get_str("streaming.userAgent", "Keplr/1.0");
            let url = str_arg("url");
            let name = opt_str("name").unwrap_or_else(|| "Remote Playlist".into());
            let folder = str_arg("folder");
            let kind = opt_str("kind").unwrap_or_else(|| "iptv".into());
            let jid = job_id.clone();

            core.rt.spawn(async move {
                let client = reqwest::Client::builder()
                    .user_agent(&ua)
                    .timeout(std::time::Duration::from_secs(30))
                    .build();
                let bytes = match client {
                    Ok(c) => match c.get(&url).send().await {
                        Ok(r) if r.status().is_success() => r.bytes().await.map(|b| b.to_vec()).map_err(anyhow::Error::from),
                        Ok(r) => Err(anyhow::anyhow!("HTTP {}", r.status())),
                        Err(e) => Err(anyhow::Error::from(e)),
                    },
                    Err(e) => Err(anyhow::Error::from(e)),
                };
                match bytes {
                    Ok(b) => {
                        let ext = url.split('.').last().unwrap_or("m3u8").to_string();
                        let ev2 = events.clone();
                        let jid2 = jid.clone();
                        let c2 = cancel.clone();
                        let res = tokio::task::spawn_blocking(move || {
                            store.import_from_bytes(&b, &name, &folder, &url, &kind, &ext, c2, |count| {
                                ev2.emit("playlist://import-progress", &json!({
                                    "jobId": jid2, "status": "running", "playlistId": Value::Null, "importedCount": count, "error": ""
                                }));
                            })
                        }).await;
                        cancels.lock().unwrap().remove(&jid);
                        match res {
                            Ok(Ok((pl_id, count))) => events.emit("playlist://import-progress", &json!({
                                "jobId": jid, "status": "completed", "playlistId": pl_id, "importedCount": count, "error": ""
                            })),
                            Ok(Err(e)) => events.emit("playlist://import-progress", &json!({
                                "jobId": jid, "status": "failed", "playlistId": Value::Null, "importedCount": 0, "error": e.to_string()
                            })),
                            Err(e) => events.emit("playlist://import-progress", &json!({
                                "jobId": jid, "status": "failed", "playlistId": Value::Null, "importedCount": 0, "error": e.to_string()
                            })),
                        }
                    }
                    Err(e) => {
                        cancels.lock().unwrap().remove(&jid);
                        events.emit("playlist://import-progress", &json!({
                            "jobId": jid, "status": "failed", "playlistId": Value::Null, "importedCount": 0, "error": e.to_string()
                        }));
                    }
                }
            });
            Ok(json!(job_id))
        }
        "playlist.cancelImport" => {
            if let Some(flag) = core.import_cancels.lock().unwrap().get(&str_arg("jobId")) {
                flag.store(true, Ordering::SeqCst);
            }
            Ok(Value::Null)
        }

        // --- IPTV & Streams ---
        "epg.importFile" => {
            let bytes = std::fs::read(str_arg("path"))?;
            let (c, p) = core.epg.import_xmltv_bytes(&bytes)?;
            Ok(json!([c, p]))
        }
        "epg.importUrl" => {
            let url = str_arg("url");
            let ua = core.settings.get_str("streaming.userAgent", "Keplr/1.0");
            let epg = core.epg.clone();
            let (c, p) = core.rt.block_on(async move {
                let client = reqwest::Client::builder().user_agent(&ua).timeout(std::time::Duration::from_secs(30)).build()?;
                let bytes = client.get(&url).send().await?.error_for_status()?.bytes().await?;
                tokio::task::spawn_blocking(move || epg.import_xmltv_bytes(&bytes)).await?
            })?;
            Ok(json!([c, p]))
        }
        "epg.nowNext" => Ok(serde_json::to_value(core.epg.now_and_next(&str_arg("channelId"))?)?),
        "epg.schedule" => Ok(serde_json::to_value(core.epg.channel_schedule(&str_arg("channelId"), i64_arg("limit").unwrap_or(24))?)?),
        "streams.list" => Ok(serde_json::to_value(core.streams.list()?)?),
        "streams.save" => Ok(json!(core.streams.save_stream(&str_arg("name"), &str_arg("url"), &str_arg("userAgent"))?)),
        "streams.delete" => { core.streams.delete_stream(i64_arg("id").unwrap_or(0))?; Ok(Value::Null) }

        // --- Recording, Clipping & Thumbnails ---
        "recording.listJobs" => Ok(serde_json::to_value(core.recording.list_jobs())?),
        "recording.startJob" => {
            let req: ClipRequest = serde_json::from_value(args.get("request").cloned().unwrap_or(args))?;
            Ok(json!(core.recording.start_job(req)?))
        }
        "recording.cancelJob" => { core.recording.cancel_job(args.get("id").and_then(|v| v.as_u64()).unwrap_or(0))?; Ok(Value::Null) }
        "recording.precisionAdvisory" => {
            let m: RecordingMode = serde_json::from_value(args.get("mode").cloned().unwrap_or(json!("localLosslessCopy")))?;
            Ok(Value::String(precision_advisory(m).to_string()))
        }
        "recording.defaultOutputDir" => {
            let cfg = core.settings.get_str("recording.outputDir", "");
            Ok(Value::String(if cfg.is_empty() {
                core.paths.recordings_dir.to_string_lossy().into_owned()
            } else {
                cfg
            }))
        }
        "thumbnail.get" => {
            let src = str_arg("source");
            let ts = f64_arg("timestampSec").unwrap_or(0.0);
            let thumbs = core.thumbnails.clone();
            let path = core.rt.block_on(async move { thumbs.get_or_generate(src, ts).await })?;
            Ok(Value::String(path))
        }

        // --- Audio EQ & Visualizer ---
        "audio.getEqualizer" => {
            let cur = core.equalizer.read().map(|g| g.clone()).unwrap_or_default();
            let presets: Vec<(&str, [f64; 10])> = equalizer_presets();
            Ok(json!({ "current": cur, "presets": presets }))
        }
        "audio.setEqualizer" => {
            let eq: EqualizerState = serde_json::from_value(args.get("eq").cloned().unwrap_or(args))?;
            let af = build_mpv_equalizer_af(&eq);
            if let Ok(mut g) = core.equalizer.write() {
                *g = eq.clone();
            }
            let _ = core.settings.set("audio.equalizerEnabled".into(), Value::Bool(eq.enabled));
            let _ = core.settings.set("audio.equalizerPreset".into(), Value::String(eq.preset));
            core.mpv.set_audio_filter(&af)?;
            Ok(Value::Null)
        }
        "audio.setVisualizer" => {
            let on = bool_arg("enabled").unwrap_or(false);
            let _ = core.settings.set("audio.visualizerEnabled".into(), Value::Bool(on));
            core.visualizer.set_enabled(on);
            Ok(Value::Null)
        }

        // --- Media Library ---
        "library.listFolders" => Ok(serde_json::to_value(core.library.list_folders()?)?),
        "library.addFolder" => {
            let id = core.library.add_folder(&str_arg("path"))?;
            let _ = core.library.start_scan();
            Ok(json!(id))
        }
        "library.removeFolder" => { core.library.remove_folder(i64_arg("id").unwrap_or(0))?; Ok(Value::Null) }
        "library.startScan" => { core.library.start_scan()?; Ok(Value::Null) }
        "library.cancelScan" => { core.library.cancel_scan(); Ok(Value::Null) }
        "library.query" => {
            let items = core.library.query_items(
                &str_arg("search"),
                opt_str("filter").as_deref().unwrap_or("all"),
                i64_arg("collectionId"),
                i64_arg("limit").unwrap_or(200),
                i64_arg("offset").unwrap_or(0),
            )?;
            Ok(serde_json::to_value(items)?)
        }
        "library.toggleFavorite" => Ok(json!(core.library.toggle_favorite(i64_arg("mediaId").unwrap_or(0))?)),
        "library.listCollections" => Ok(serde_json::to_value(core.library.list_collections()?)?),
        "library.createCollection" => Ok(json!(core.library.create_collection(&str_arg("name"))?)),
        "library.addToCollection" => {
            core.library.add_to_collection(i64_arg("collectionId").unwrap_or(0), i64_arg("mediaId").unwrap_or(0))?;
            Ok(Value::Null)
        }

        // --- Plugins ---
        "plugins.list" => Ok(serde_json::to_value(core.plugins.list())?),
        "plugins.reload" => Ok(serde_json::to_value(core.plugins.discover_and_load()?)?),
        "plugins.setEnabled" => Ok(serde_json::to_value(core.plugins.set_enabled(&str_arg("pluginId"), bool_arg("enabled").unwrap_or(false))?)?),
        "plugins.setPermission" => Ok(serde_json::to_value(core.plugins.set_permission(
            &str_arg("pluginId"),
            &str_arg("permission"),
            bool_arg("granted").unwrap_or(false),
        )?)?),
        "plugins.updateConfig" => Ok(serde_json::to_value(core.plugins.update_config(
            &str_arg("pluginId"),
            args.get("config").cloned().unwrap_or(json!({})),
        )?)?),
        "plugins.mergeConfig" => Ok(serde_json::to_value(core.plugins.merge_config(
            &str_arg("pluginId"),
            args.get("patch").cloned().unwrap_or(json!({})),
        )?)?),
        "plugins.getConfig" => {
            let pid = str_arg("pluginId");
            let info = core.plugins.get_plugin(&pid).ok_or_else(|| anyhow::anyhow!("Plugin not found: {pid}"))?;
            Ok(info.config)
        }
        "plugins.enableWithPermissions" => Ok(serde_json::to_value(
            core.plugins.enable_with_manifest_permissions(&str_arg("pluginId"))?,
        )?),
        "plugins.installArchive" => {
            let p = PathBuf::from(str_arg("filePath"));
            Ok(serde_json::to_value(core.plugins.install_archive(&p)?)?)
        }
        "plugins.installFolder" => {
            let p = PathBuf::from(str_arg("dirPath"));
            Ok(serde_json::to_value(core.plugins.install_folder(&p)?)?)
        }
        "plugins.uninstall" => Ok(serde_json::to_value(
            core.plugins.uninstall_plugin(&str_arg("pluginId"))?,
        )?),
        "plugins.httpRequestAsync" => {
            let pid = str_arg("pluginId");
            let req_id = str_arg("requestId");
            let method = str_arg("method");
            let url = str_arg("url");
            let headers = args.get("headers").cloned().unwrap_or(json!({}));
            let body = args.get("body").cloned().unwrap_or(Value::Null);
            core.plugins.require_active(&pid, &["network.http"])?;
            let ev = core.events.clone();
            core.rt.spawn(async move {
                let res = async {
                    let client = reqwest::Client::builder()
                        .user_agent("Keplr/1.0")
                        .timeout(std::time::Duration::from_secs(15))
                        .build()?;
                    let m = reqwest::Method::from_bytes(
                        if method.trim().is_empty() { "GET" } else { method.trim() }.to_ascii_uppercase().as_bytes()
                    )?;
                    let mut req = client.request(m, &url);
                    let mut has_ct = false;
                    if let Some(hmap) = headers.as_object() {
                        for (k, v) in hmap {
                            if k.eq_ignore_ascii_case("content-type") {
                                has_ct = true;
                            }
                            if let Some(vs) = v.as_str() {
                                req = req.header(k.as_str(), vs);
                            }
                        }
                    }
                    if !body.is_null() {
                        if let Some(s) = body.as_str() {
                            let tr = s.trim_start();
                            if !has_ct && (tr.starts_with('{') || tr.starts_with('[')) {
                                req = req.header("Content-Type", "application/json");
                            }
                            req = req.body(s.to_string());
                        } else {
                            if !has_ct {
                                req = req.header("Content-Type", "application/json");
                            }
                            req = req.body(serde_json::to_string(&body).unwrap_or_default());
                        }
                    }
                    let resp = req.send().await?;
                    let status = resp.status().as_u16();
                    let ok = resp.status().is_success();
                    let text = resp.text().await.unwrap_or_default();
                    let parsed = serde_json::from_str::<Value>(&text).ok();
                    anyhow::Ok(json!({
                        "requestId": req_id,
                        "pluginId": pid,
                        "ok": ok,
                        "status": status,
                        "text": text,
                        "json": parsed,
                        "error": if ok { Value::Null } else { json!(format!("HTTP {}", status)) },
                    }))
                }.await;

                match res {
                    Ok(payload) => ev.emit("plugin://httpResponse", &payload),
                    Err(e) => ev.emit("plugin://httpResponse", &json!({
                        "requestId": req_id,
                        "pluginId": pid,
                        "ok": false,
                        "status": 0,
                        "text": "",
                        "json": Value::Null,
                        "error": e.to_string(),
                    })),
                }
            });
            Ok(json!({ "queued": true }))
        }
        "playback.playThemeAudio" => {
            let pid = str_arg("pluginId");
            if !pid.is_empty() {
                core.plugins.require_active(&pid, &["audio.theme"])?;
            }
            let url = str_arg("url");
            let vol = f64_arg("volume").unwrap_or(35.0);
            let hdrs = str_arg("headers");
            core.theme_audio.play(&url, vol, if hdrs.is_empty() { None } else { Some(&hdrs) })?;
            Ok(json!({ "ok": true }))
        }
        "playback.setThemeVolume" => {
            core.theme_audio.set_volume(f64_arg("volume").unwrap_or(35.0));
            Ok(json!({ "ok": true }))
        }
        "playback.stopThemeAudio" => {
            core.theme_audio.stop();
            Ok(json!({ "ok": true }))
        }

        // --- Updates & App Info ---
        "updates.check" => {
            let upd = core.updates.clone();
            let res = core.rt.block_on(async move { upd.check_for_updates().await });
            Ok(serde_json::to_value(res)?)
        }
        "updates.download" => {
            let m: UpdateManifest = serde_json::from_value(args.get("manifest").cloned().unwrap_or(args))?;
            let upd = core.updates.clone();
            let path = core.rt.block_on(async move { upd.download_and_verify(m).await })?;
            Ok(Value::String(path))
        }
        "app.pathsInfo" => Ok(json!({
            "version": env!("CARGO_PKG_VERSION"),
            "portable": core.paths.portable,
            "configDir": core.paths.config_dir,
            "dataDir": core.paths.data_dir,
            "cacheDir": core.paths.cache_dir,
            "pluginsDir": core.paths.plugins_dir,
            "recordingsDir": core.paths.recordings_dir,
            "screenshotsDir": core.paths.screenshots_dir,
        })),

        _ => anyhow::bail!("Unknown method: {method}"),
    }
}
