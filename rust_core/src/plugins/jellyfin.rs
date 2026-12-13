use crate::plugins::PluginManager;
use anyhow::{Context, Result};
use reqwest::{Client, Method, RequestBuilder};
use serde_json::{json, Map, Value};
use sha2::{Digest, Sha256};
use std::time::Duration;

pub const JELLYFIN_PLUGIN_ID: &str = "keplr.streaming.jellyfin";

fn http_client() -> Result<Client> {
    Client::builder()
        .user_agent("Keplr/1.0")
        .timeout(Duration::from_secs(15))
        .build()
        .context("Failed to initialize HTTP client")
}

pub fn normalize_server_url(raw: &str) -> Result<String> {
    let mut s = raw.trim().trim_end_matches('/').to_string();
    if s.is_empty() {
        anyhow::bail!("Jellyfin server URL is required");
    }
    if !s.starts_with("http://") && !s.starts_with("https://") {
        s = format!("http://{s}");
    }
    Ok(s)
}

pub fn encode_uri_component(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for b in input.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(b as char);
            }
            _ => {
                out.push('%');
                out.push_str(&format!("{b:02X}"));
            }
        }
    }
    out
}

fn ensure_device_id(existing: &str) -> String {
    let trimmed = existing.trim();
    if !trimmed.is_empty() {
        return trimmed.to_string();
    }
    let host = std::env::var("COMPUTERNAME")
        .or_else(|_| std::env::var("HOSTNAME"))
        .unwrap_or_else(|_| "desktop".into());
    let mut hasher = Sha256::new();
    hasher.update(b"keplr-jellyfin-device:");
    hasher.update(host.as_bytes());
    let hex = format!("{:x}", hasher.finalize());
    format!("keplr-{}", &hex[..16])
}

fn build_auth_header(device_id: &str, token: Option<&str>) -> String {
    let clean_dev = device_id.replace('"', "");
    match token {
        Some(t) if !t.trim().is_empty() => {
            let clean_tok = t.replace('"', "");
            format!(
                "MediaBrowser Client=\"Keplr\", Device=\"Keplr Desktop\", DeviceId=\"{clean_dev}\", Version=\"1.0.0\", Token=\"{clean_tok}\""
            )
        }
        _ => format!(
            "MediaBrowser Client=\"Keplr\", Device=\"Keplr Desktop\", DeviceId=\"{clean_dev}\", Version=\"1.0.0\""
        ),
    }
}

fn apply_jf_headers(req: RequestBuilder, device_id: &str, token: Option<&str>) -> RequestBuilder {
    let auth = build_auth_header(device_id, token);
    let mut r = req
        .header("Authorization", &auth)
        .header("X-Emby-Authorization", &auth);
    if let Some(t) = token {
        if !t.trim().is_empty() {
            r = r.header("X-Emby-Token", t.trim());
        }
    }
    r
}

async fn send_json(
    client: &Client,
    method: Method,
    url: &str,
    device_id: &str,
    token: Option<&str>,
    body: Option<Value>,
) -> Result<Value> {
    let mut req = client.request(method, url);
    req = apply_jf_headers(req, device_id, token);
    if let Some(b) = body {
        req = req
            .header("Content-Type", "application/json")
            .body(serde_json::to_string(&b)?);
    }
    let resp = req.send().await.with_context(|| format!("Request failed: {url}"))?;
    let status = resp.status();
    let text = resp.text().await.unwrap_or_default();
    if !status.is_success() {
        let brief = text.chars().take(240).collect::<String>();
        anyhow::bail!("Jellyfin returned HTTP {}: {}", status.as_u16(), brief);
    }
    if text.trim().is_empty() {
        return Ok(Value::Null);
    }
    Ok(serde_json::from_str(&text).unwrap_or(Value::String(text)))
}

async fn send_empty(
    client: &Client,
    method: Method,
    url: &str,
    device_id: &str,
    token: Option<&str>,
    body: Option<Value>,
) -> Result<()> {
    let mut req = client.request(method, url);
    req = apply_jf_headers(req, device_id, token);
    if let Some(b) = body {
        req = req
            .header("Content-Type", "application/json")
            .body(serde_json::to_string(&b)?);
    }
    let resp = req.send().await.with_context(|| format!("Request failed: {url}"))?;
    let status = resp.status();
    if !status.is_success() {
        let text = resp.text().await.unwrap_or_default();
        anyhow::bail!("Jellyfin returned HTTP {}: {}", status.as_u16(), text);
    }
    Ok(())
}

fn image_url(server: &str, item_id: &str, kind: &str, tag: Option<&str>, max_w: u32, token: &str) -> String {
    let mut url = format!("{server}/Items/{item_id}/Images/{kind}?fillWidth={max_w}&quality=90");
    if let Some(t) = tag {
        if !t.is_empty() {
            url.push_str("&tag=");
            url.push_str(&encode_uri_component(t));
        }
    }
    if !token.is_empty() {
        url.push_str("&api_key=");
        url.push_str(&encode_uri_component(token));
    }
    url
}

fn format_compact_duration(sec: f64) -> String {
    let total = sec.max(0.0).round() as u64;
    let h = total / 3600;
    let m = (total % 3600) / 60;
    if h > 0 {
        format!("{h}h {m:02}m")
    } else if m > 0 {
        format!("{m}m")
    } else if total > 0 {
        format!("{total}s")
    } else {
        String::new()
    }
}

pub fn normalize_item(item: &Value, server: &str, token: &str) -> Value {
    let id = item.get("Id").and_then(|v| v.as_str()).unwrap_or_default();
    let name = item.get("Name").and_then(|v| v.as_str()).unwrap_or("Untitled");
    let item_type = item.get("Type").and_then(|v| v.as_str()).unwrap_or("");
    let collection_type = item.get("CollectionType").and_then(|v| v.as_str()).unwrap_or("");
    let series_name = item.get("SeriesName").and_then(|v| v.as_str()).unwrap_or("");
    let series_id = item.get("SeriesId").and_then(|v| v.as_str()).unwrap_or("");
    let season_id = item.get("SeasonId").and_then(|v| v.as_str()).unwrap_or("");
    let season_num = item.get("ParentIndexNumber").and_then(|v| v.as_i64()).unwrap_or(0);
    let ep_num = item.get("IndexNumber").and_then(|v| v.as_i64()).unwrap_or(0);
    let year = item.get("ProductionYear").and_then(|v| v.as_i64()).unwrap_or(0);
    let official_rating = item.get("OfficialRating").and_then(|v| v.as_str()).unwrap_or("");
    let community_rating = item.get("CommunityRating").and_then(|v| v.as_f64()).unwrap_or(0.0);
    let overview = item.get("Overview").and_then(|v| v.as_str()).unwrap_or("");

    let runtime_ticks = item.get("RunTimeTicks").and_then(|v| v.as_i64()).unwrap_or(0);
    let duration_sec = (runtime_ticks as f64) / 10_000_000.0;

    let ud = item.get("UserData");
    let pos_ticks = ud
        .and_then(|u| u.get("PlaybackPositionTicks"))
        .and_then(|v| v.as_i64())
        .unwrap_or(0);
    let resume_sec = (pos_ticks as f64) / 10_000_000.0;
    let played = ud.and_then(|u| u.get("Played")).and_then(|v| v.as_bool()).unwrap_or(false);
    let is_favorite = ud
        .and_then(|u| u.get("IsFavorite"))
        .and_then(|v| v.as_bool())
        .unwrap_or(false);
    let unplayed_count = ud
        .and_then(|u| u.get("UnplayedItemCount"))
        .and_then(|v| v.as_i64())
        .unwrap_or(0);
    let progress_ratio = if duration_sec > 1.0 && resume_sec > 0.0 {
        (resume_sec / duration_sec).clamp(0.0, 1.0)
    } else {
        0.0
    };

    let primary_tag = item
        .get("ImageTags")
        .and_then(|t| t.get("Primary"))
        .and_then(|v| v.as_str());
    let series_primary_tag = item
        .get("SeriesPrimaryImageTag")
        .and_then(|v| v.as_str());

    let poster_url = if primary_tag.is_some() {
        image_url(server, id, "Primary", primary_tag, 360, token)
    } else if !series_id.is_empty() && series_primary_tag.is_some() {
        image_url(server, series_id, "Primary", series_primary_tag, 360, token)
    } else if !id.is_empty() && (item_type == "CollectionFolder" || item_type == "UserView") {
        image_url(server, id, "Primary", None, 360, token)
    } else {
        String::new()
    };

    let thumb_url = if primary_tag.is_some() {
        image_url(server, id, "Primary", primary_tag, 480, token)
    } else {
        poster_url.clone()
    };

    let backdrop_tag = item
        .get("BackdropImageTags")
        .and_then(|a| a.as_array())
        .and_then(|a| a.first())
        .and_then(|v| v.as_str());
    let parent_backdrop_id = item
        .get("ParentBackdropItemId")
        .and_then(|v| v.as_str())
        .unwrap_or("");
    let parent_backdrop_tag = item
        .get("ParentBackdropImageTags")
        .and_then(|a| a.as_array())
        .and_then(|a| a.first())
        .and_then(|v| v.as_str());

    let backdrop_url = if let Some(bt) = backdrop_tag {
        image_url(server, id, "Backdrop", Some(bt), 1280, token)
    } else if !parent_backdrop_id.is_empty() {
        image_url(server, parent_backdrop_id, "Backdrop", parent_backdrop_tag, 1280, token)
    } else {
        poster_url.clone()
    };

    let ep_code = if item_type == "Episode" && (season_num > 0 || ep_num > 0) {
        format!("S{:02}E{:02}", season_num.max(0), ep_num.max(0))
    } else {
        String::new()
    };

    let mut sub_parts = Vec::new();
    if item_type == "Episode" {
        if !series_name.is_empty() {
            sub_parts.push(series_name.to_string());
        }
        if !ep_code.is_empty() {
            sub_parts.push(ep_code.clone());
        }
    } else if year > 0 {
        sub_parts.push(year.to_string());
    }
    let dur_str = format_compact_duration(duration_sec);
    if !dur_str.is_empty() {
        sub_parts.push(dur_str);
    }
    if item_type == "Series" && unplayed_count > 0 {
        sub_parts.push(format!("{unplayed_count} unwatched"));
    }

    let mut media_source_id = String::new();
    let mut video_codec = String::new();
    let mut resolution_label = String::new();
    let mut container = String::new();
    let mut audio_streams = Vec::new();
    let mut subtitle_streams = Vec::new();

    if let Some(ms) = item
        .get("MediaSources")
        .and_then(|v| v.as_array())
        .and_then(|a| a.first())
    {
        media_source_id = ms.get("Id").and_then(|v| v.as_str()).unwrap_or(id).to_string();
        container = ms.get("Container").and_then(|v| v.as_str()).unwrap_or("").to_string();
        if let Some(streams) = ms.get("MediaStreams").and_then(|v| v.as_array()) {
            for s in streams {
                let stype = s.get("Type").and_then(|v| v.as_str()).unwrap_or("");
                let idx = s.get("Index").and_then(|v| v.as_i64()).unwrap_or(-1);
                let codec = s.get("Codec").and_then(|v| v.as_str()).unwrap_or("");
                let lang = s.get("Language").and_then(|v| v.as_str()).unwrap_or("");
                let disp = s
                    .get("DisplayTitle")
                    .and_then(|v| v.as_str())
                    .or_else(|| s.get("Title").and_then(|v| v.as_str()))
                    .unwrap_or("");
                let is_default = s.get("IsDefault").and_then(|v| v.as_bool()).unwrap_or(false);
                let is_external = s.get("IsExternal").and_then(|v| v.as_bool()).unwrap_or(false);

                match stype {
                    "Video" if video_codec.is_empty() => {
                        video_codec = codec.to_uppercase();
                        let w = s.get("Width").and_then(|v| v.as_i64()).unwrap_or(0);
                        let h = s.get("Height").and_then(|v| v.as_i64()).unwrap_or(0);
                        if w > 0 && h > 0 {
                            resolution_label = if h >= 2000 {
                                format!("4K ({w}x{h})")
                            } else if h >= 1000 {
                                format!("1080p ({w}x{h})")
                            } else {
                                format!("{h}p ({w}x{h})")
                            };
                        }
                    }
                    "Audio" => {
                        let ch = s.get("Channels").and_then(|v| v.as_i64()).unwrap_or(0);
                        let label = if !disp.is_empty() {
                            disp.to_string()
                        } else {
                            format!(
                                "{} {} {}",
                                if lang.is_empty() { "Audio" } else { lang },
                                codec.to_uppercase(),
                                if ch > 0 { format!("{ch}ch") } else { String::new() }
                            )
                            .trim()
                            .to_string()
                        };
                        audio_streams.push(json!({
                            "index": idx,
                            "codec": codec,
                            "lang": lang,
                            "label": label,
                            "isDefault": is_default,
                        }));
                    }
                    "Subtitle" => {
                        let label = if !disp.is_empty() {
                            disp.to_string()
                        } else {
                            format!(
                                "{} ({})",
                                if lang.is_empty() { "Subtitle" } else { lang },
                                codec.to_uppercase()
                            )
                        };
                        subtitle_streams.push(json!({
                            "index": idx,
                            "codec": codec,
                            "lang": lang,
                            "label": label,
                            "isDefault": is_default,
                            "isExternal": is_external,
                            "isText": matches!(codec.to_ascii_lowercase().as_str(), "srt" | "subrip" | "ass" | "ssa" | "vtt" | "webvtt"),
                        }));
                    }
                    _ => {}
                }
            }
        }
    }

    json!({
        "id": id,
        "name": name,
        "itemType": item_type,
        "collectionType": collection_type,
        "subtitle": sub_parts.join(" · "),
        "seriesName": series_name,
        "seriesId": series_id,
        "seasonId": season_id,
        "seasonNumber": season_num,
        "episodeNumber": ep_num,
        "episodeCode": ep_code,
        "year": year,
        "officialRating": official_rating,
        "rating": (community_rating * 10.0).round() / 10.0,
        "overview": overview,
        "durationSec": duration_sec,
        "resumeSec": resume_sec,
        "progressRatio": progress_ratio,
        "played": played,
        "isFavorite": is_favorite,
        "unplayedCount": unplayed_count,
        "posterUrl": poster_url,
        "thumbUrl": thumb_url,
        "backdropUrl": backdrop_url,
        "mediaSourceId": media_source_id,
        "container": container,
        "videoCodec": video_codec,
        "resolutionLabel": resolution_label,
        "audioStreams": audio_streams,
        "subtitleStreams": subtitle_streams,
    })
}

pub fn plugin_status(plugins: &PluginManager) -> Value {
    let info = plugins.get_plugin(JELLYFIN_PLUGIN_ID);
    let (enabled, granted, cfg) = match info {
        Some(i) => (i.enabled, i.granted_permissions, i.config),
        None => (false, Vec::new(), json!({})),
    };
    let has_network = granted.iter().any(|p| p == "network.http");
    let has_stream = granted.iter().any(|p| p == "streaming.provide");
    let has_subs = granted.iter().any(|p| p == "subtitles.provide");
    let server_url = cfg.get("serverUrl").and_then(|v| v.as_str()).unwrap_or("");
    let server_name = cfg.get("serverName").and_then(|v| v.as_str()).unwrap_or("");
    let username = cfg.get("username").and_then(|v| v.as_str()).unwrap_or("");
    let user_id = cfg.get("userId").and_then(|v| v.as_str()).unwrap_or("");
    let token = cfg.get("accessToken").and_then(|v| v.as_str()).unwrap_or("");
    let bitrate = cfg.get("preferredBitrateMbps").and_then(|v| v.as_i64()).unwrap_or(0);
    let device_id = ensure_device_id(cfg.get("deviceId").and_then(|v| v.as_str()).unwrap_or(""));

    json!({
        "pluginId": JELLYFIN_PLUGIN_ID,
        "pluginEnabled": enabled,
        "hasPermissions": has_network && has_stream,
        "hasSubtitlesPermission": has_subs,
        "grantedPermissions": granted,
        "serverUrl": server_url,
        "serverName": server_name,
        "username": username,
        "userId": user_id,
        "deviceId": device_id,
        "preferredBitrateMbps": bitrate,
        "connected": enabled && has_network && has_stream && !server_url.is_empty() && !user_id.is_empty() && !token.is_empty(),
    })
}

fn require_auth_ctx(plugins: &PluginManager, perms: &[&str]) -> Result<(String, String, String, String)> {
    let cfg = plugins.require_active(JELLYFIN_PLUGIN_ID, perms)?;
    let server = normalize_server_url(cfg.get("serverUrl").and_then(|v| v.as_str()).unwrap_or(""))?;
    let user_id = cfg.get("userId").and_then(|v| v.as_str()).unwrap_or("").trim().to_string();
    let token = cfg.get("accessToken").and_then(|v| v.as_str()).unwrap_or("").trim().to_string();
    let device_id = ensure_device_id(cfg.get("deviceId").and_then(|v| v.as_str()).unwrap_or(""));
    if user_id.is_empty() || token.is_empty() {
        anyhow::bail!("Not signed in to Jellyfin. Please sign in first.");
    }
    Ok((server, user_id, token, device_id))
}

pub async fn test_server(plugins: &PluginManager, server_raw: &str) -> Result<Value> {
    let cfg = plugins.require_active(JELLYFIN_PLUGIN_ID, &["network.http"])?;
    let server = normalize_server_url(server_raw)?;
    let device_id = ensure_device_id(cfg.get("deviceId").and_then(|v| v.as_str()).unwrap_or(""));
    let client = http_client()?;

    let info_url = format!("{server}/System/Info/Public");
    let qc_url = format!("{server}/QuickConnect/Enabled");
    let (info_res, qc_res) = tokio::join!(
        send_json(&client, Method::GET, &info_url, &device_id, None, None),
        send_json(&client, Method::GET, &qc_url, &device_id, None, None),
    );
    let info = info_res?;
    let qc_enabled = qc_res.ok().and_then(|v| v.as_bool()).unwrap_or(false);

    Ok(json!({
        "serverUrl": server,
        "serverName": info.get("ServerName").and_then(|v| v.as_str()).unwrap_or("Jellyfin Server"),
        "version": info.get("Version").and_then(|v| v.as_str()).unwrap_or(""),
        "quickConnectEnabled": qc_enabled,
    }))
}

async fn finish_auth_response(
    plugins: &PluginManager,
    client: &Client,
    server: &str,
    device_id: &str,
    auth: Value,
) -> Result<Value> {
    let token = auth
        .get("AccessToken")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    let user = auth.get("User");
    let user_id = user
        .and_then(|u| u.get("Id"))
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    let username = user
        .and_then(|u| u.get("Name"))
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    if token.is_empty() || user_id.is_empty() {
        anyhow::bail!("Jellyfin authentication did not return AccessToken and User.Id");
    }

    let server_name = send_json(
        client,
        Method::GET,
        &format!("{server}/System/Info/Public"),
        device_id,
        Some(&token),
        None,
    )
    .await
    .ok()
    .and_then(|v| v.get("ServerName").and_then(|s| s.as_str()).map(String::from))
    .unwrap_or_else(|| "Jellyfin Server".to_string());

    let mut patch = Map::new();
    patch.insert("serverUrl".into(), Value::String(server.to_string()));
    patch.insert("serverName".into(), Value::String(server_name));
    patch.insert("userId".into(), Value::String(user_id));
    patch.insert("username".into(), Value::String(username));
    patch.insert("accessToken".into(), Value::String(token));
    patch.insert("deviceId".into(), Value::String(device_id.to_string()));
    plugins.merge_config(JELLYFIN_PLUGIN_ID, Value::Object(patch))?;

    Ok(plugin_status(plugins))
}

pub async fn login(plugins: &PluginManager, server_raw: &str, username: &str, password: &str) -> Result<Value> {
    let cfg = plugins.require_active(JELLYFIN_PLUGIN_ID, &["network.http", "streaming.provide"])?;
    let server = normalize_server_url(server_raw)?;
    let device_id = ensure_device_id(cfg.get("deviceId").and_then(|v| v.as_str()).unwrap_or(""));
    let client = http_client()?;

    let auth = send_json(
        &client,
        Method::POST,
        &format!("{server}/Users/AuthenticateByName"),
        &device_id,
        None,
        Some(json!({ "Username": username.trim(), "Pw": password })),
    )
    .await?;

    finish_auth_response(plugins, &client, &server, &device_id, auth).await
}

pub async fn quick_connect_start(plugins: &PluginManager, server_raw: &str) -> Result<Value> {
    let cfg = plugins.require_active(JELLYFIN_PLUGIN_ID, &["network.http"])?;
    let server = normalize_server_url(server_raw)?;
    let device_id = ensure_device_id(cfg.get("deviceId").and_then(|v| v.as_str()).unwrap_or(""));
    let client = http_client()?;

    let res = send_json(
        &client,
        Method::POST,
        &format!("{server}/QuickConnect/Initiate"),
        &device_id,
        None,
        None,
    )
    .await?;

    Ok(json!({
        "serverUrl": server,
        "secret": res.get("Secret").and_then(|v| v.as_str()).unwrap_or(""),
        "code": res.get("Code").and_then(|v| v.as_str()).unwrap_or(""),
    }))
}

pub async fn quick_connect_check(plugins: &PluginManager, server_raw: &str, secret: &str) -> Result<Value> {
    let cfg = plugins.require_active(JELLYFIN_PLUGIN_ID, &["network.http", "streaming.provide"])?;
    let server = normalize_server_url(server_raw)?;
    let device_id = ensure_device_id(cfg.get("deviceId").and_then(|v| v.as_str()).unwrap_or(""));
    let client = http_client()?;

    let url = format!("{server}/QuickConnect/Connect?secret={}", encode_uri_component(secret));
    let check = send_json(&client, Method::GET, &url, &device_id, None, None).await?;
    let authed = check.get("Authenticated").and_then(|v| v.as_bool()).unwrap_or(false);
    if !authed {
        return Ok(json!({ "authenticated": false }));
    }

    let auth = send_json(
        &client,
        Method::POST,
        &format!("{server}/Users/AuthenticateWithQuickConnect"),
        &device_id,
        None,
        Some(json!({ "Secret": secret })),
    )
    .await?;
    let st = finish_auth_response(plugins, &client, &server, &device_id, auth).await?;
    Ok(json!({ "authenticated": true, "status": st }))
}

pub async fn logout(plugins: &PluginManager) -> Result<Value> {
    if let Ok((server, _, token, device_id)) = require_auth_ctx(plugins, &["network.http"]) {
        if let Ok(client) = http_client() {
            let _ = send_empty(
                &client,
                Method::POST,
                &format!("{server}/Sessions/Logout"),
                &device_id,
                Some(&token),
                None,
            )
            .await;
        }
    }
    let mut patch = Map::new();
    patch.insert("userId".into(), Value::String(String::new()));
    patch.insert("username".into(), Value::String(String::new()));
    patch.insert("accessToken".into(), Value::String(String::new()));
    let _ = plugins.merge_config(JELLYFIN_PLUGIN_ID, Value::Object(patch));
    Ok(plugin_status(plugins))
}

pub async fn home(plugins: &PluginManager) -> Result<Value> {
    let (server, user_id, token, device_id) = require_auth_ctx(plugins, &["network.http"])?;
    let client = http_client()?;
    let fields = "Overview,PrimaryImageAspectRatio,RunTimeTicks,UserData,MediaSources";

    let views_url = format!("{server}/Users/{user_id}/Views");
    let resume_url = format!("{server}/Users/{user_id}/Items/Resume?Limit=16&Recursive=true&Fields={fields}&MediaTypes=Video");
    let nextup_url = format!("{server}/Shows/NextUp?UserId={user_id}&Limit=16&Fields={fields}");
    let latest_url = format!("{server}/Users/{user_id}/Items/Latest?Limit=18&Fields={fields}");

    let (views_res, resume_res, nextup_res, latest_res) = tokio::join!(
        send_json(&client, Method::GET, &views_url, &device_id, Some(&token), None),
        send_json(&client, Method::GET, &resume_url, &device_id, Some(&token), None),
        send_json(&client, Method::GET, &nextup_url, &device_id, Some(&token), None),
        send_json(&client, Method::GET, &latest_url, &device_id, Some(&token), None),
    );

    let map_items = |val: Option<Value>| -> Vec<Value> {
        let Some(v) = val else { return Vec::new() };
        let arr = v
            .get("Items")
            .and_then(|x| x.as_array())
            .or_else(|| v.as_array());
        arr.map(|list| {
            list.iter()
                .map(|it| normalize_item(it, &server, &token))
                .collect()
        })
        .unwrap_or_default()
    };

    let views = map_items(views_res.ok())
        .into_iter()
        .filter(|v| {
            let ct = v.get("collectionType").and_then(|x| x.as_str()).unwrap_or("");
            !matches!(ct, "books" | "photos" | "playlists")
        })
        .collect::<Vec<_>>();

    Ok(json!({
        "libraries": views,
        "continueWatching": map_items(resume_res.ok()),
        "nextUp": map_items(nextup_res.ok()),
        "latest": map_items(latest_res.ok()),
    }))
}

pub async fn library_items(
    plugins: &PluginManager,
    parent_id: &str,
    search: &str,
    filter: &str,
    sort_by: &str,
    limit: i64,
    start_index: i64,
) -> Result<Value> {
    let (server, user_id, token, device_id) = require_auth_ctx(plugins, &["network.http"])?;
    let client = http_client()?;

    let mut params = vec![
        ("Recursive".to_string(), "true".to_string()),
        ("Fields".to_string(), "Overview,PrimaryImageAspectRatio,RunTimeTicks,UserData".to_string()),
        ("Limit".to_string(), limit.clamp(1, 200).to_string()),
        ("StartIndex".to_string(), start_index.max(0).to_string()),
        ("ImageTypeLimit".to_string(), "1".to_string()),
        ("EnableImageTypes".to_string(), "Primary,Backdrop".to_string()),
    ];
    if !parent_id.trim().is_empty() {
        params.push(("ParentId".into(), parent_id.trim().to_string()));
    }
    if !search.trim().is_empty() {
        params.push(("SearchTerm".into(), search.trim().to_string()));
    }

    match filter {
        "unwatched" => params.push(("Filters".into(), "IsUnplayed".into())),
        "favorites" => params.push(("Filters".into(), "IsFavorite".into())),
        "movies" => params.push(("IncludeItemTypes".into(), "Movie".into())),
        "series" => params.push(("IncludeItemTypes".into(), "Series".into())),
        _ => {
            if parent_id.trim().is_empty() || !search.trim().is_empty() {
                params.push(("IncludeItemTypes".into(), "Movie,Series,Episode,MusicAlbum,Audio".into()));
            }
        }
    }

    let (sort_field, sort_order) = match sort_by {
        "name" => ("SortName", "Ascending"),
        "year" => ("ProductionYear,SortName", "Descending"),
        "rating" => ("CommunityRating,SortName", "Descending"),
        _ => ("DateCreated,SortName", "Descending"),
    };
    params.push(("SortBy".into(), sort_field.into()));
    params.push(("SortOrder".into(), sort_order.into()));

    let qs = params
        .into_iter()
        .map(|(k, v)| format!("{}={}", k, encode_uri_component(&v)))
        .collect::<Vec<_>>()
        .join("&");
    let url = format!("{server}/Users/{user_id}/Items?{qs}");
    let raw = send_json(&client, Method::GET, &url, &device_id, Some(&token), None).await?;
    let total = raw.get("TotalRecordCount").and_then(|v| v.as_i64()).unwrap_or(0);
    let items = raw
        .get("Items")
        .and_then(|v| v.as_array())
        .map(|arr| arr.iter().map(|i| normalize_item(i, &server, &token)).collect::<Vec<_>>())
        .unwrap_or_default();

    Ok(json!({ "total": total, "items": items }))
}

pub async fn item_details(plugins: &PluginManager, item_id: &str) -> Result<Value> {
    let (server, user_id, token, device_id) = require_auth_ctx(plugins, &["network.http"])?;
    let client = http_client()?;

    let item_url = format!("{server}/Users/{user_id}/Items/{item_id}?Fields=Overview,MediaSources,UserData");
    let item_raw = send_json(&client, Method::GET, &item_url, &device_id, Some(&token), None).await?;
    let mut item_norm = normalize_item(&item_raw, &server, &token);
    let item_type = item_norm.get("itemType").and_then(|v| v.as_str()).unwrap_or("").to_string();

    if item_type == "Series" {
        let seasons_url = format!("{server}/Shows/{item_id}/Seasons?UserId={user_id}&Fields=Overview,UserData");
        let seasons_raw = send_json(&client, Method::GET, &seasons_url, &device_id, Some(&token), None).await?;
        let seasons = seasons_raw
            .get("Items")
            .and_then(|v| v.as_array())
            .map(|arr| arr.iter().map(|s| normalize_item(s, &server, &token)).collect::<Vec<_>>())
            .unwrap_or_default();
        if let Some(obj) = item_norm.as_object_mut() {
            obj.insert("seasons".into(), Value::Array(seasons));
        }
        return Ok(item_norm);
    }

    let pb_url = format!("{server}/Items/{item_id}/PlaybackInfo?UserId={user_id}");
    if let Ok(pb_raw) = send_json(&client, Method::GET, &pb_url, &device_id, Some(&token), None).await {
        if let Some(ms) = pb_raw.get("MediaSources").and_then(|v| v.as_array()) {
            let mut merged = item_raw.clone();
            if let Some(obj) = merged.as_object_mut() {
                obj.insert("MediaSources".into(), Value::Array(ms.clone()));
            }
            item_norm = normalize_item(&merged, &server, &token);
        }
    }

    Ok(item_norm)
}

pub async fn episodes(plugins: &PluginManager, series_id: &str, season_id: &str) -> Result<Value> {
    let (server, user_id, token, device_id) = require_auth_ctx(plugins, &["network.http"])?;
    let client = http_client()?;

    let mut url = format!("{server}/Shows/{series_id}/Episodes?UserId={user_id}&Fields=Overview,MediaSources,UserData,ImageTags");
    if !season_id.trim().is_empty() {
        url.push_str("&SeasonId=");
        url.push_str(&encode_uri_component(season_id.trim()));
    }
    let raw = send_json(&client, Method::GET, &url, &device_id, Some(&token), None).await?;
    let items = raw
        .get("Items")
        .and_then(|v| v.as_array())
        .map(|arr| arr.iter().map(|e| normalize_item(e, &server, &token)).collect::<Vec<_>>())
        .unwrap_or_default();
    Ok(Value::Array(items))
}

pub fn build_playback_urls(
    server: &str,
    token: &str,
    item_id: &str,
    media_source_id: &str,
    play_session_id: &str,
    audio_stream_index: i64,
    subtitle_stream_index: i64,
    subtitle_codec: &str,
    subtitle_is_external: bool,
    max_bitrate_mbps: i64,
) -> (String, String, String) {
    let ms = if media_source_id.is_empty() { item_id } else { media_source_id };
    let (play_url, play_method) = if max_bitrate_mbps <= 0 {
        let mut u = format!(
            "{server}/Videos/{item_id}/stream?Static=true&MediaSourceId={}&PlaySessionId={}&api_key={}",
            encode_uri_component(ms),
            encode_uri_component(play_session_id),
            encode_uri_component(token),
        );
        if audio_stream_index >= 0 {
            u.push_str(&format!("&AudioStreamIndex={audio_stream_index}"));
        }
        (u, "DirectPlay".to_string())
    } else {
        let bps = max_bitrate_mbps * 1_000_000;
        let mut u = format!(
            "{server}/Videos/{item_id}/master.m3u8?MediaSourceId={}&PlaySessionId={}&VideoCodec=h264&AudioCodec=aac&MaxStreamingBitrate={bps}&api_key={}",
            encode_uri_component(ms),
            encode_uri_component(play_session_id),
            encode_uri_component(token),
        );
        if audio_stream_index >= 0 {
            u.push_str(&format!("&AudioStreamIndex={audio_stream_index}"));
        }
        (u, "Transcode".to_string())
    };

    let ext_sub_url = if subtitle_stream_index >= 0 && (subtitle_is_external || max_bitrate_mbps > 0) {
        let ext = match subtitle_codec.to_ascii_lowercase().as_str() {
            "ass" | "ssa" => "ass",
            "vtt" | "webvtt" => "vtt",
            _ => "srt",
        };
        format!(
            "{server}/Videos/{item_id}/{ms}/Subtitles/{subtitle_stream_index}/0/Stream.{ext}?api_key={}",
            encode_uri_component(token)
        )
    } else {
        String::new()
    };

    (play_url, play_method, ext_sub_url)
}

pub async fn build_playback_plan(
    plugins: &PluginManager,
    item_id: &str,
    audio_stream_index: i64,
    subtitle_stream_index: i64,
    max_bitrate_mbps: i64,
    from_start: bool,
) -> Result<Value> {
    let (server, user_id, token, device_id) =
        require_auth_ctx(plugins, &["network.http", "streaming.provide"])?;
    let client = http_client()?;

    let details = item_details(plugins, item_id).await?;
    let ms_id = details
        .get("mediaSourceId")
        .and_then(|v| v.as_str())
        .filter(|s| !s.is_empty())
        .unwrap_or(item_id)
        .to_string();
    let play_session_id = format!("keplr-{}", std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis())
        .unwrap_or(1));

    let mut sub_codec = String::new();
    let mut sub_ext = false;
    if subtitle_stream_index >= 0 {
        if let Some(subs) = details.get("subtitleStreams").and_then(|v| v.as_array()) {
            if let Some(found) = subs.iter().find(|s| s.get("index").and_then(|x| x.as_i64()) == Some(subtitle_stream_index)) {
                sub_codec = found.get("codec").and_then(|v| v.as_str()).unwrap_or("").to_string();
                sub_ext = found.get("isExternal").and_then(|v| v.as_bool()).unwrap_or(false);
            }
        }
    }

    let (play_url, play_method, mut ext_sub_url) = build_playback_urls(
        &server,
        &token,
        item_id,
        &ms_id,
        &play_session_id,
        audio_stream_index,
        subtitle_stream_index,
        &sub_codec,
        sub_ext,
        max_bitrate_mbps,
    );
    if !ext_sub_url.is_empty() && plugins.require_active(JELLYFIN_PLUGIN_ID, &["subtitles.provide"]).is_err() {
        ext_sub_url.clear();
    }

    let name = details.get("name").and_then(|v| v.as_str()).unwrap_or("Jellyfin Stream");
    let series_name = details.get("seriesName").and_then(|v| v.as_str()).unwrap_or("");
    let ep_code = details.get("episodeCode").and_then(|v| v.as_str()).unwrap_or("");
    let year = details.get("year").and_then(|v| v.as_i64()).unwrap_or(0);
    let display_title = if !series_name.is_empty() && !ep_code.is_empty() {
        format!("{series_name} — {ep_code} · {name}")
    } else if year > 0 {
        format!("{name} ({year})")
    } else {
        name.to_string()
    };

    let start_sec = if from_start {
        0.0
    } else {
        details.get("resumeSec").and_then(|v| v.as_f64()).unwrap_or(0.0)
    };

    // Build season episode queue so Next/Previous work naturally across episodes
    let mut queue_entries = Vec::new();
    let mut queue_index = 0usize;
    let item_type = details.get("itemType").and_then(|v| v.as_str()).unwrap_or("");
    let series_id = details.get("seriesId").and_then(|v| v.as_str()).unwrap_or("");
    let season_id = details.get("seasonId").and_then(|v| v.as_str()).unwrap_or("");

    if item_type == "Episode" && !series_id.is_empty() {
        let mut ep_url = format!("{server}/Shows/{series_id}/Episodes?UserId={user_id}&Fields=UserData,MediaSources");
        if !season_id.is_empty() {
            ep_url.push_str("&SeasonId=");
            ep_url.push_str(&encode_uri_component(season_id));
        }
        if let Ok(raw_eps) = send_json(&client, Method::GET, &ep_url, &device_id, Some(&token), None).await {
            if let Some(arr) = raw_eps.get("Items").and_then(|v| v.as_array()) {
                for ep in arr {
                    let ep_norm = normalize_item(ep, &server, &token);
                    let eid = ep_norm.get("id").and_then(|v| v.as_str()).unwrap_or("");
                    if eid.is_empty() {
                        continue;
                    }
                    let ems = ep_norm.get("mediaSourceId").and_then(|v| v.as_str()).unwrap_or(eid);
                    let ename = ep_norm.get("name").and_then(|v| v.as_str()).unwrap_or("Episode");
                    let ecode = ep_norm.get("episodeCode").and_then(|v| v.as_str()).unwrap_or("");
                    let eseries = ep_norm.get("seriesName").and_then(|v| v.as_str()).unwrap_or(series_name);
                    let etitle = if !eseries.is_empty() && !ecode.is_empty() {
                        format!("{eseries} — {ecode} · {ename}")
                    } else {
                        ename.to_string()
                    };
                    let (ep_play_url, ep_method, _) = build_playback_urls(
                        &server,
                        &token,
                        eid,
                        ems,
                        &play_session_id,
                        if eid == item_id { audio_stream_index } else { -1 },
                        -1,
                        "",
                        false,
                        max_bitrate_mbps,
                    );
                    if eid == item_id {
                        queue_index = queue_entries.len();
                    }
                    queue_entries.push(json!({
                        "url": if eid == item_id { play_url.clone() } else { ep_play_url },
                        "title": etitle,
                        "startAtSec": if eid == item_id { start_sec } else { 0.0 },
                        "jellyfinItemId": eid,
                        "mediaSourceId": ems,
                        "playSessionId": play_session_id,
                        "playMethod": ep_method,
                        "externalSubUrl": if eid == item_id { ext_sub_url.clone() } else { String::new() },
                    }));
                }
            }
        }
    }

    if queue_entries.is_empty() {
        queue_entries.push(json!({
            "url": play_url,
            "title": display_title,
            "startAtSec": start_sec,
            "jellyfinItemId": item_id,
            "mediaSourceId": ms_id,
            "playSessionId": play_session_id,
            "playMethod": play_method,
            "externalSubUrl": ext_sub_url,
        }));
    }

    Ok(json!({
        "itemId": item_id,
        "mediaSourceId": ms_id,
        "playSessionId": play_session_id,
        "playMethod": play_method,
        "playUrl": play_url,
        "title": display_title,
        "startAtSec": start_sec,
        "externalSubUrl": ext_sub_url,
        "audioStreamIndex": audio_stream_index,
        "subtitleStreamIndex": subtitle_stream_index,
        "queue": queue_entries,
        "queueIndex": queue_index,
    }))
}

pub async fn toggle_favorite(plugins: &PluginManager, item_id: &str, favorite: bool) -> Result<Value> {
    let (server, user_id, token, device_id) = require_auth_ctx(plugins, &["network.http"])?;
    let client = http_client()?;
    let url = format!("{server}/Users/{user_id}/FavoriteItems/{item_id}");
    let method = if favorite { Method::POST } else { Method::DELETE };
    let res = send_json(&client, method, &url, &device_id, Some(&token), None).await?;
    let is_fav = res.get("IsFavorite").and_then(|v| v.as_bool()).unwrap_or(favorite);
    Ok(json!({ "itemId": item_id, "isFavorite": is_fav }))
}

pub async fn toggle_played(plugins: &PluginManager, item_id: &str, played: bool) -> Result<Value> {
    let (server, user_id, token, device_id) = require_auth_ctx(plugins, &["network.http"])?;
    let client = http_client()?;
    let url = format!("{server}/Users/{user_id}/PlayedItems/{item_id}");
    let method = if played { Method::POST } else { Method::DELETE };
    let res = send_json(&client, method, &url, &device_id, Some(&token), None).await?;
    let is_played = res.get("Played").and_then(|v| v.as_bool()).unwrap_or(played);
    Ok(json!({ "itemId": item_id, "played": is_played }))
}

pub async fn report_session(
    plugins: &PluginManager,
    action: &str,
    item_id: &str,
    media_source_id: &str,
    play_session_id: &str,
    play_method: &str,
    position_sec: f64,
    is_paused: bool,
) -> Result<Value> {
    let (server, _, token, device_id) = require_auth_ctx(plugins, &["network.http"])?;
    let client = http_client()?;
    let endpoint = match action {
        "start" => "/Sessions/Playing",
        "stop" => "/Sessions/Playing/Stopped",
        _ => "/Sessions/Playing/Progress",
    };
    let ticks = (position_sec.max(0.0) * 10_000_000.0).round() as i64;
    let body = json!({
        "ItemId": item_id,
        "MediaSourceId": if media_source_id.is_empty() { item_id } else { media_source_id },
        "PlaySessionId": play_session_id,
        "PlayMethod": if play_method.is_empty() { "DirectPlay" } else { play_method },
        "PositionTicks": ticks,
        "IsPaused": is_paused,
        "CanSeek": true,
    });
    send_empty(
        &client,
        Method::POST,
        &format!("{server}{endpoint}"),
        &device_id,
        Some(&token),
        Some(body),
    )
    .await?;
    Ok(json!({ "ok": true }))
}
