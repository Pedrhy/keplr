use crate::playback::ffi::*;
use anyhow::Result;
use std::sync::{Arc, Mutex};

struct SendMpv(*mut mpv_handle);
unsafe impl Send for SendMpv {}

#[derive(Clone, Default)]
pub struct ThemeAudioPlayer {
    inner: Arc<Mutex<Option<SendMpv>>>,
}

impl ThemeAudioPlayer {
    pub fn new() -> Self {
        Self::default()
    }

    fn ensure_handle(guard: &mut Option<SendMpv>) -> Result<*mut mpv_handle> {
        if let Some(ref h) = *guard {
            return Ok(h.0);
        }
        let ctx = unsafe { mpv_create() };
        if ctx.is_null() {
            anyhow::bail!("Failed to create background theme audio mpv_handle");
        }
        let _ = set_option_str(ctx, "vid", "no");
        let _ = set_option_str(ctx, "vo", "null");
        let _ = set_option_str(ctx, "audio-display", "no");
        let _ = set_option_str(ctx, "loop-file", "inf");
        let _ = set_option_str(ctx, "keep-open", "no");
        let _ = set_option_str(ctx, "idle", "yes");
        let _ = set_option_str(ctx, "terminal", "no");
        let _ = set_option_str(ctx, "user-agent", "Keplr/1.0");
        let rc = unsafe { mpv_initialize(ctx) };
        if rc < 0 {
            unsafe { mpv_terminate_destroy(ctx) };
            anyhow::bail!("Failed to initialize background theme audio mpv: {}", error_to_string(rc));
        }
        *guard = Some(SendMpv(ctx));
        Ok(ctx)
    }

    pub fn play(&self, url: &str, volume: f64, headers: Option<&str>) -> Result<()> {
        let trimmed = url.trim();
        if trimmed.is_empty() {
            return Ok(());
        }
        let mut guard = self.inner.lock().map_err(|_| anyhow::anyhow!("Theme audio lock poisoned"))?;
        let ctx = Self::ensure_handle(&mut guard)?;
        if let Some(hdrs) = headers {
            if !hdrs.trim().is_empty() {
                let _ = set_property_str(ctx, "http-header-fields", hdrs);
            }
        }
        let _ = set_property_f64(ctx, "volume", volume.clamp(0.0, 100.0));
        let _ = set_property_flag(ctx, "pause", false);
        command_async(ctx, &["loadfile", trimmed, "replace"]).map_err(|e| anyhow::anyhow!(e))?;
        Ok(())
    }

    pub fn set_volume(&self, volume: f64) {
        if let Ok(guard) = self.inner.lock() {
            if let Some(ref h) = *guard {
                let _ = set_property_f64(h.0, "volume", volume.clamp(0.0, 100.0));
            }
        }
    }

    pub fn stop(&self) {
        if let Ok(guard) = self.inner.lock() {
            if let Some(ref h) = *guard {
                let _ = command_async(h.0, &["stop"]);
            }
        }
    }

    pub fn shutdown(&self) {
        if let Ok(mut guard) = self.inner.lock() {
            if let Some(h) = guard.take() {
                unsafe { mpv_terminate_destroy(h.0) };
            }
        }
    }
}
