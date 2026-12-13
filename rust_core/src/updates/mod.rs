use crate::app::paths::AppPaths;
use crate::events::EventBus;
use crate::plugins::semver_gte;
use crate::settings::SettingsStore;
use anyhow::Result;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::fs::File;
use std::io::Write;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UpdateManifest {
    pub version: String,
    pub release_notes: String,
    pub download_url: String,
    pub sha256: String,
    pub published_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UpdateCheckResult {
    pub current_version: String,
    pub update_available: bool,
    pub latest: Option<UpdateManifest>,
    pub staged_path: Option<String>,
    pub verified: bool,
    pub message: String,
}

#[derive(Clone)]
pub struct UpdateService {
    paths: AppPaths,
    settings: SettingsStore,
    events: EventBus,
}

impl UpdateService {
    pub fn new(events: EventBus, paths: AppPaths, settings: SettingsStore) -> Self {
        Self {
            paths,
            settings,
            events,
        }
    }

    pub async fn check_for_updates(&self) -> UpdateCheckResult {
        let cur = env!("CARGO_PKG_VERSION").to_string();
        let url = self.settings.get_str("updates.manifestUrl", "");
        if url.trim().is_empty() {
            return UpdateCheckResult {
                current_version: cur,
                update_available: false,
                latest: None,
                staged_path: None,
                verified: false,
                message: "No update manifest URL configured".into(),
            };
        }

        let client = match reqwest::Client::builder()
            .timeout(std::time::Duration::from_secs(10))
            .user_agent("Keplr-Updater/1.0")
            .build()
        {
            Ok(c) => c,
            Err(e) => {
                return UpdateCheckResult {
                    current_version: cur,
                    update_available: false,
                    latest: None,
                    staged_path: None,
                    verified: false,
                    message: format!("HTTP client error: {e}"),
                };
            }
        };

        match client.get(&url).send().await {
            Ok(resp) if resp.status().is_success() => match resp.bytes().await {
                Ok(bytes) => match serde_json::from_slice::<UpdateManifest>(&bytes) {
                    Ok(manifest) => {
                        let update_available = manifest.version != cur && !semver_gte(&cur, &manifest.version);
                        UpdateCheckResult {
                            current_version: cur,
                            update_available,
                            message: if update_available {
                                format!("Update {} available", manifest.version)
                            } else {
                                "Keplr is up to date".into()
                            },
                            latest: Some(manifest),
                            staged_path: None,
                            verified: false,
                        }
                    }
                    Err(e) => UpdateCheckResult {
                        current_version: cur,
                        update_available: false,
                        latest: None,
                        staged_path: None,
                        verified: false,
                        message: format!("Invalid release manifest: {e}"),
                    },
                },
                Err(e) => UpdateCheckResult {
                    current_version: cur,
                    update_available: false,
                    latest: None,
                    staged_path: None,
                    verified: false,
                    message: format!("Failed to read release manifest: {e}"),
                },
            },
            Ok(resp) => UpdateCheckResult {
                current_version: cur,
                update_available: false,
                latest: None,
                staged_path: None,
                verified: false,
                message: format!("Update check returned HTTP {}", resp.status()),
            },
            Err(e) => UpdateCheckResult {
                current_version: cur,
                update_available: false,
                latest: None,
                staged_path: None,
                verified: false,
                message: format!("Offline / unreachable: {e}"),
            },
        }
    }

    /// Downloads an update package to the isolated staging directory and verifies its SHA-256 digest.
    /// Never overwrites user config or data directories.
    pub async fn download_and_verify(&self, manifest: UpdateManifest) -> Result<String> {
        let client = reqwest::Client::builder()
            .user_agent("Keplr-Updater/1.0")
            .build()?;
        let mut resp = client.get(&manifest.download_url).send().await?.error_for_status()?;
        let total = resp.content_length().unwrap_or(0);

        let file_name = manifest
            .download_url
            .rsplit('/')
            .next()
            .filter(|s| !s.is_empty())
            .unwrap_or("keplr-update-package.bin");
        let dest = self.paths.updates_staging_dir.join(file_name);
        let tmp = dest.with_extension("part");

        let mut file = File::create(&tmp)?;
        let mut hasher = Sha256::new();
        let mut received = 0u64;

        while let Some(chunk) = resp.chunk().await? {
            file.write_all(&chunk)?;
            hasher.update(&chunk);
            received += chunk.len() as u64;
            let pct = if total > 0 {
                (received as f64 / total as f64) * 100.0
            } else {
                0.0
            };
            self.events.emit("updates://download-progress", &pct);
        }
        file.flush()?;
        drop(file);

        let actual_sha = hex::encode(hasher.finalize());
        if !manifest.sha256.trim().is_empty()
            && !actual_sha.eq_ignore_ascii_case(manifest.sha256.trim())
        {
            let _ = std::fs::remove_file(&tmp);
            anyhow::bail!(
                "Update integrity verification failed! Expected SHA-256 {}, got {}",
                manifest.sha256,
                actual_sha
            );
        }

        std::fs::rename(&tmp, &dest)?;
        Ok(dest.to_string_lossy().into_owned())
    }
}
