use serde::Serialize;
use std::sync::{Arc, RwLock};

pub type RawEventFn = Arc<dyn Fn(&str, &str) + Send + Sync>;

#[derive(Clone, Default)]
pub struct EventBus {
    sink: Arc<RwLock<Option<RawEventFn>>>,
}

impl EventBus {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn set_sink(&self, cb: RawEventFn) {
        if let Ok(mut g) = self.sink.write() {
            *g = Some(cb);
        }
    }

    pub fn clear_sink(&self) {
        if let Ok(mut g) = self.sink.write() {
            *g = None;
        }
    }

    pub fn emit_str(&self, event_name: &str, payload_json: &str) {
        if let Ok(g) = self.sink.read() {
            if let Some(ref cb) = *g {
                cb(event_name, payload_json);
            }
        }
    }

    pub fn emit<T: Serialize>(&self, event_name: &str, payload: &T) {
        if let Ok(json) = serde_json::to_string(payload) {
            self.emit_str(event_name, &json);
        }
    }
}
